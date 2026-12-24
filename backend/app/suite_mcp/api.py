"""Stateless Streamable HTTP subset and authenticated connection management."""
import json
import logging
from hashlib import sha256
from time import time
from urllib.parse import parse_qsl, urlsplit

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
from . import oauth, tools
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
    return {"resource": oauth.resource(), "authorization_servers": [settings.MCP_ISSUER],
            "scopes_supported": list(tools.SCOPES), "bearer_methods_supported": ["header"]}


@router.get("/.well-known/oauth-authorization-server", dependencies=[Depends(public)])
def metadata():
    issuer = settings.MCP_ISSUER
    return {"issuer": issuer, "authorization_endpoint": issuer + "/oauth/authorize",
            "token_endpoint": issuer + "/oauth/token", "response_types_supported": ["code"],
            "grant_types_supported": ["authorization_code", "refresh_token"],
            "authorization_response_iss_parameter_supported": True,
            "token_endpoint_auth_methods_supported": ["none", "client_secret_post"],
            "code_challenge_methods_supported": ["S256"], "scopes_supported": list(tools.SCOPES)}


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
        result = await run_in_threadpool(oauth.exchange, request, dict(pairs))
    except (ValueError, HTTPException):
        return JSONResponse({"error": "invalid_grant"}, 400, headers=NO_CACHE)
    return JSONResponse(result, headers=NO_CACHE)


class Decision(BaseModel):
    model_config = ConfigDict(extra="forbid")
    ticket: str = Field(max_length=12000)
    review: str | None = None
    scopes: list[str] | None = Field(default=None, max_length=len(tools.SCOPES))


@router.post(oauth.MANAGE + "/consent")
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
    requested = set(data["scopes"]).intersection(spec["scopes"])
    allowed = {tools.READS[name].scope for name in tools.discover(db, user, requested)}
    if body.scopes is None:
        return JSONResponse({"name": spec["name"], "company": company, "branch": branch,
                             "review": oauth.sign("review", {"request": data["jti"], "actor": [tenant, company, branch, session, user.id]}, 600),
                             "destination": urlsplit(data["redirect"]).netloc,
                             "permissions": {k: tools.SCOPES[k] for k in sorted(allowed)}}, headers=NO_CACHE)
    review = oauth.verify(body.review, "review")
    if (review["request"] != data["jti"] or review["actor"] != [tenant, company, branch, session, user.id]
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
    code = oauth.grant_token(grant, tenant, "code", 90)
    audit(db, grant, "consent")
    return JSONResponse({"redirect": oauth.callback(data, code)}, headers=NO_CACHE)


@router.get(oauth.MANAGE)
def connections(db=Depends(get_db), user=Depends(get_current_user)):
    company, _, _ = oauth.identity(db, user)
    if not oauth.configured():
        return {"enabled": False, "connections": []}
    rows = db.query(Connection).filter_by(company_id=company, user_id=user.id, revoked=None).filter(
        Connection.expires > time(), Connection.version > 0).all()
    events = db.query(Event).filter_by(company_id=company, user_id=user.id).order_by(
        Event.timestamp.desc()).limit(20).all()
    return JSONResponse({"enabled": True, "url": oauth.resource(), "permissions": tools.SCOPES,
        "connections": [{"id": g.id, "name": settings.MCP_CLIENTS.get(g.client, {}).get("name", g.client),
                         "scopes": g.scopes, "expires": g.expires, "branch": g.branch_id} for g in rows],
        "events": [{"at": e.timestamp, "action": e.action, "outcome": e.outcome,
                    "client": e.client, "count": e.count} for e in events]}, headers=NO_CACHE)


@router.post(oauth.MANAGE + "/{ident}/revoke")
def revoke(ident: str, db=Depends(get_db), user=Depends(get_current_user)):
    company, _, _ = oauth.identity(db, user)
    grant = db.query(Connection).filter_by(id=ident, company_id=company, user_id=user.id).first()
    if not grant:
        raise HTTPException(404)
    grant.revoked = int(time())
    audit(db, grant, "disconnect")
    return {"revoked": True}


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
        audit(db, grant, method, count=len(available))
        return {"tools": available}
    if method != "tools/call":
        raise LookupError
    name = next((n for n, r in tools.READS.items() if n.replace(".", "_") == params.get("name")
                 and r.scope in grant.scopes), None)
    if not name:
        audit(db, grant, "unknown_tool", "denied")
        raise ValueError
    try:
        result = tools.execute(request.app, db, user, authorization, name, params.get("arguments", {}))
    except (HTTPException, ValueError) as exc:
        audit(db, grant, name, "denied")
        message = ("Result exceeds the company data limit. Reduce the page size or date range."
                   if getattr(exc, "status_code", None) == 413 else "Read unavailable or invalid input.")
        return {"isError": True, "content": [{"type": "text", "text": message}]}
    except Exception as exc:
        db.rollback()
        logger.error("MCP read failed tool=%s error=%s", name, type(exc).__name__)
        audit(db, grant, name, "failed")
        return {"isError": True, "content": [{"type": "text", "text": "Read unavailable."}]}
    audit(db, grant, name, count=len(result["items"]))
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
