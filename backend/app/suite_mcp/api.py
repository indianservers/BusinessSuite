"""Stateless Streamable HTTP subset and authenticated connection management."""
import base64
import json
import logging
from hashlib import sha256
from time import time
from urllib.parse import parse_qsl, unquote_plus, urlsplit

import anyio
from fastapi import APIRouter, Depends, HTTPException, Request, Response
from sqlalchemy.exc import IntegrityError
from fastapi.responses import JSONResponse, RedirectResponse
from pydantic import BaseModel, ConfigDict, Field
from starlette.concurrency import run_in_threadpool

from app.core.config import settings
from app.core.deps import get_current_user, get_db
from app.core.middleware.audit import client_addresses
from app.core.request_limits import consume, enabled, security_transaction
from . import oauth, tools, proposals
from .models import Connection, Event, audit

router = APIRouter(tags=["AI connections"])
NO_CACHE = {"Cache-Control": "no-store", "Pragma": "no-cache"}
VERSIONS = ("2025-11-25", "2025-06-18", "2025-03-26")
logger = logging.getLogger(__name__)
workers = anyio.CapacityLimiter(8)


def public(request: Request):
    if not oauth.configured():
        raise HTTPException(404)
    if (request.headers.get("host") != urlsplit(settings.MCP_ISSUER).netloc
            or request.headers.get("x-suite-tenant")):
        raise HTTPException(400)
    if enabled(request):
        ip = client_addresses(request)[0]
        maximum = 120 if request.url.path.startswith("/oauth/") else 1200
        retry = security_transaction(request, lambda db: consume(
            db, [(f"mcp-public:{request.url.path}:{ip}", maximum, 60)]))
        if retry:
            raise HTTPException(429, headers={"Retry-After": str(retry)})


@router.get("/.well-known/oauth-protected-resource/mcp", dependencies=[Depends(public)])
@router.get("/.well-known/oauth-protected-resource", dependencies=[Depends(public)])
def resource_metadata():
    return JSONResponse({"resource": oauth.resource(), "authorization_servers": [settings.MCP_ISSUER],
                         "scopes_supported": list(tools.SCOPES), "bearer_methods_supported": ["header"]},
                        headers=NO_CACHE)


@router.get("/.well-known/oauth-authorization-server", dependencies=[Depends(public)])
def metadata():
    issuer = settings.MCP_ISSUER
    return JSONResponse({"issuer": issuer, "authorization_endpoint": issuer + "/oauth/authorize",
            "token_endpoint": issuer + "/oauth/token", "response_types_supported": ["code"],
            "grant_types_supported": ["authorization_code", "refresh_token"],
            "authorization_response_iss_parameter_supported": True,
            "token_endpoint_auth_methods_supported": ["none", "client_secret_post", "client_secret_basic"],
            "code_challenge_methods_supported": ["S256"], "scopes_supported": list(tools.SCOPES)}, headers=NO_CACHE)


@router.get("/oauth/authorize", dependencies=[Depends(public)])
def authorize(request: Request):
    if len(request.query_params.multi_items()) != len(request.query_params):
        raise HTTPException(400)
    ticket = oauth.start(request.query_params)
    return RedirectResponse(settings.MCP_WEB_ORIGIN + "/settings/ai-connections#request=" + ticket,
                            status_code=302, headers=NO_CACHE)


async def bounded(request, mime):
    if request.headers.get("content-type", "").split(";")[0].strip().lower() != mime:
        raise HTTPException(415)
    data = bytearray()
    async for chunk in request.stream():
        if len(chunk) + len(data) > 16384:
            raise HTTPException(413)
        data.extend(chunk)
    return data


@router.post("/oauth/token", dependencies=[Depends(public)])
async def token(request: Request):
    body = await bounded(request, "application/x-www-form-urlencoded")
    try:
        pairs = parse_qsl(body.decode(), keep_blank_values=True, max_num_fields=16)
        if len(dict(pairs)) != len(pairs):
            raise ValueError
        form = dict(pairs)
        auth = request.headers.getlist("authorization")
        if auth:
            scheme, _, encoded = auth[0].partition(" ")
            if len(auth) != 1 or scheme.lower() != "basic" or "client_secret" in form:
                raise ValueError
            pair = base64.b64decode(encoded, validate=True).decode()
            ident, separator, secret = pair.partition(":")
            ident = unquote_plus(ident, errors="strict")
            if not separator or not secret or form.get("client_id", ident) != ident:
                raise ValueError
            form.update(client_id=ident, client_secret=unquote_plus(secret, errors="strict"))
        result = await run_in_threadpool(oauth.exchange, request, form)
    except (ValueError, HTTPException):
        return JSONResponse({"error": "invalid_grant"}, 400, headers=NO_CACHE)
    return JSONResponse(result, headers=NO_CACHE)


class Decision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    ticket: str = Field(max_length=12000)
    review: str | None = None
    scopes: list[str] | None = Field(default=None, max_length=len(tools.SCOPES))


@router.post("/api/v1/ai-operator/suite/connections/consent")
def consent(body: Decision, db=Depends(get_db), user=Depends(get_current_user)):
    data = oauth.verify(body.ticket, "request")
    spec = oauth.client_config(data["client"])
    company, branch, session = oauth.identity(db, user)
    tenant = db.info.get("tenant_uuid")
    oauth.permitted(spec, company, tenant)
    if spec["redirect_uri"] != data["redirect"]:
        raise HTTPException(403)
    if body.scopes == []:
        return JSONResponse({"redirect": oauth.callback(data)}, headers=NO_CACHE)
    pack = oauth.pack_binding(db)
    requested = set(data["scopes"]).intersection(spec["scopes"])
    allowed = {tools.READS[name].scope for name in tools.discover(db, user, requested)}
    allowed.update(proposals.ACTIONS[name].scope for name in proposals.discover(db, user, requested))
    if body.scopes is None:
        return JSONResponse({"name": spec["name"], "company": company, "branch": branch,
                             "pack": pack["key"] if pack else None,
                             "review": oauth.sign("review", {"request": data["jti"], "actor": [tenant, company, branch, session, user.id, pack]}, 600),
                             "destination": urlsplit(data["redirect"]).netloc,
                             "permissions": {k: tools.SCOPES[k] for k in sorted(allowed)}}, headers=NO_CACHE)
    review = oauth.verify(body.review, "review")
    if (review["request"] != data["jti"] or review["actor"] != [tenant, company, branch, session, user.id, pack]
            or not set(body.scopes) <= allowed):
        raise HTTPException(403)
    # One authorization request produces at most one code in the selected database.
    ident = sha256(data["jti"].encode()).hexdigest()[:32]
    grant = Connection(id=ident, user_id=user.id, company_id=company, branch_id=branch, session_id=session,
                       client=data["client"], scopes=sorted(set(body.scopes)), redirect_uri=data["redirect"],
                       challenge=data["challenge"], expires=int(time()) + 30 * 86400)
    db.add(grant)
    try:
        db.flush()
    except IntegrityError:
        db.rollback()
        raise HTTPException(409, "Restart the connection request") from None
    code = oauth.grant_token(grant, tenant, "code", 90, pack)
    audit(db, grant, "consent")
    return JSONResponse({"redirect": oauth.callback(data, code)}, headers=NO_CACHE)


@router.get("/api/v1/ai-operator/suite/connections")
def connections(db=Depends(get_db), user=Depends(get_current_user)):
    company, _, _ = oauth.identity(db, user)
    if not oauth.configured():
        return {"enabled": False, "connections": []}
    rows = db.query(Connection).filter_by(company_id=company, user_id=user.id, revoked=None).filter(
        Connection.expires > time(), Connection.version > 0).all()
    events = db.query(Event).filter_by(company_id=company, user_id=user.id).order_by(
        Event.timestamp.desc()).limit(20).all()
    apps = [{"id": client, "name": spec["name"], "confidential": "secret" in spec}
            for client, spec in settings.MCP_CLIENTS.items() if oauth.valid_client(client, spec)
            and f"{db.info.get('tenant_uuid') or 'legacy'}:{company}" in spec["companies"]]
    return JSONResponse({"enabled": True, "apps": apps, "pack": bool(db.info.get("business_pack_scope")), "url": oauth.resource(), "permissions": tools.SCOPES,
        "connections": [{"id": g.id, "name": settings.MCP_CLIENTS.get(g.client, {}).get("name", g.client),
                         "scopes": g.scopes, "expires": g.expires, "branch": g.branch_id} for g in rows],
        "events": [{"at": e.timestamp, "action": e.action, "outcome": e.outcome,
                    "client": e.client, "count": e.count} for e in events]}, headers=NO_CACHE)


@router.post("/api/v1/ai-operator/suite/connections/{ident}/revoke")
def revoke(ident: str, db=Depends(get_db), user=Depends(get_current_user)):
    company, _, _ = oauth.identity(db, user)
    grant = db.query(Connection).filter_by(id=ident, company_id=company, user_id=user.id).first()
    if not grant:
        raise HTTPException(404)
    grant.revoked = int(time())
    audit(db, grant, "disconnect")
    return {"revoked": True}


# Use the operational branch, not the administrative all-branches GET context.
@router.post(oauth.MANAGE + "/proposals")
def reviews(proposal: int | None = None, db=Depends(get_db), user=Depends(get_current_user)):
    from app.ai_operator.suite_models import SuiteRun
    from app.ai_agents.security import verify
    company, _, session = oauth.identity(db, user)
    if not oauth.configured():
        return {"items": []}
    query = db.query(SuiteRun).filter(
        SuiteRun.user_id == user.id, SuiteRun.session_id == session,
        SuiteRun.result["mcp_origin"]["company"].as_integer() == company)
    if proposal is not None:
        query = query.filter(SuiteRun.id == proposal)
    items = []
    for run in query.order_by(SuiteRun.id.desc()).limit(30):
        origin = run.result["mcp_origin"]
        status = run.status
        if status == "awaiting_approval" and origin["expires"] <= proposals.time():
            status = "expired"
        item = {"id": run.id, "app": settings.MCP_CLIENTS.get(origin["client"], {}).get("name", origin["client"]),
                "branch": origin["branch"], "company": company, "title": run.command,
                "status": status, "expires": origin["expires"]}
        if status == "awaiting_approval":
            try:
                verify(db, user, run.security_context, history=True)
                proposals.validate_origin(db, user, run)
            except HTTPException:
                item["status"] = "unavailable"
            else:
                item.update(step=run.plan["steps"][0], plan_hash=run.plan_hash, invoice=origin.get("invoice"))
        items.append(item)
    return JSONResponse({"items": items}, headers=NO_CACHE)


def dispatch(request, message, db, grant, user, authorization):
    method, params = message["method"], message.get("params", {})
    if method == "initialize":
        version = params.get("protocolVersion")
        return {"protocolVersion": version if version in VERSIONS else VERSIONS[0],
                "capabilities": {"tools": {"listChanged": False}},
                "serverInfo": {"name": "Business Suite", "version": "1.0.0"}}
    if method == "ping":
        return {}
    if method == "tools/list":
        available = [tools.schema(n) for n in tools.discover(db, user, grant.scopes)]
        available.extend(proposals.schema(n) for n in proposals.discover(db, user, grant.scopes))
        audit(db, grant, method, count=len(available))
        return {"tools": available}
    if method != "tools/call":
        raise LookupError
    name = next((n for n, r in tools.READS.items() if n.replace(".", "_") == params.get("name")
                 and r.scope in grant.scopes), None)
    proposal = next((n for n, a in proposals.ACTIONS.items() if n == params.get("name")
                     and a.scope in grant.scopes), None)
    name = name or proposal
    if not name:
        audit(db, grant, "unknown_tool", "denied")
        raise ValueError
    try:
        execute = proposals.submit if proposal else tools.execute
        context = (db, grant, user) if proposal else (db, user)
        result = execute(request.app, *context, authorization, name, params.get("arguments", {}))
    except (HTTPException, ValueError) as exc:
        db.rollback()
        audit(db, grant, name, "denied")
        message = ("Result exceeds the company data limit. Reduce the page size or date range."
                   if getattr(exc, "status_code", None) == 413 else "Read unavailable or invalid input.")
        if proposal:
            message = ("Proposal conflict. Check the request key and target." if getattr(exc, "status_code", None) == 409
                       else "Proposal unavailable. Check permissions, target and input fields.")
            if name == "hrms_propose_leave" and getattr(exc, "status_code", None) == 422:
                message = "Check the leave type, dates and available balance in Business Suite."
        return {"isError": True, "content": [{"type": "text", "text": message}]}
    except Exception as exc:
        db.rollback()
        logger.error("MCP tool failed tool=%s error=%s", name, type(exc).__name__)
        audit(db, grant, name, "failed")
        return {"isError": True, "content": [{"type": "text", "text": "Tool unavailable."}]}
    audit(db, grant, name, "proposed" if proposal else "allowed", count=None if proposal else len(result["items"]))
    return {"structuredContent": result, "content": [{"type": "text", "text": json.dumps(result)}]}


def handle(request, message):
    bearer = request.headers.get("authorization", "")
    if not bearer.lower().startswith("bearer "):
        raise HTTPException(401)
    with oauth.connected(request, bearer[7:], "access") as (db, grant, _):
        original_version = grant.version
        retry = consume(db, [(f"mcp-org:{grant.company_id}", 600, 60),
                             (f"mcp-client:{grant.company_id}:{grant.client}", 300, 60),
                             (f"mcp-user:{grant.user_id}", 60, 60)])
        db.commit()
        if grant.version != original_version or grant.revoked or grant.expires <= time():
            raise HTTPException(401)
        if retry:
            audit(db, grant, "throttle", "denied")
            return Response(status_code=429, headers={"Retry-After": str(retry)})
        with oauth.actor(request, db, grant) as (user, authorization):
            reply = {"id": None, "jsonrpc": "2.0"}
            if (not isinstance(message, dict) or message.get("jsonrpc") != "2.0"
                    or not isinstance(message.get("method"), str)
                    or not isinstance(message.get("params", {}), dict)):
                reply["error"] = {"code": -32600, "message": "Invalid request"}
            elif "id" not in message and message["method"].startswith("notifications/"):
                return Response(status_code=202)
            elif type(message.get("id")) not in (int, str):
                reply["error"] = {"code": -32600, "message": "Invalid request id"}
            else:
                reply["id"] = message["id"]
                try:
                    reply["result"] = dispatch(request, message, db, grant, user, authorization)
                except LookupError:
                    reply["error"] = {"code": -32601, "message": "Method not found"}
                except ValueError:
                    reply["error"] = {"code": -32602, "message": "Invalid parameters"}
            return JSONResponse(reply, headers=NO_CACHE)


@router.post("/mcp", dependencies=[Depends(public)])
async def mcp(request: Request):
    if request.headers.get("origin") not in (None, settings.MCP_WEB_ORIGIN, settings.MCP_ISSUER):
        raise HTTPException(403)
    if request.headers.get("mcp-protocol-version", VERSIONS[0]) not in VERSIONS:
        raise HTTPException(400)
    try:
        if not request.headers.get("authorization"):
            raise HTTPException(401)
        body = await bounded(request, "application/json")
        try:
            message = json.loads(body)
        except (ValueError, RecursionError):
            return JSONResponse({"jsonrpc": "2.0", "id": None,
                                 "error": {"code": -32700, "message": "Parse error"}}, 400)
        # Reserve the default worker pool for the nested native API handlers.
        return await anyio.to_thread.run_sync(handle, request, message, limiter=workers)
    except HTTPException as exc:
        if exc.status_code in (413, 415, 429):
            raise
        metadata_url = settings.MCP_ISSUER + "/.well-known/oauth-protected-resource/mcp"
        return Response(status_code=401, headers={**NO_CACHE, "WWW-Authenticate":
                        f'Bearer resource_metadata="{metadata_url}"'})
