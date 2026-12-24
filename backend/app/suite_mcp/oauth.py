"""Pre-registered OAuth clients. Separate signing domain from Suite sessions."""
import base64
from contextlib import contextmanager, nullcontext
from hashlib import sha256
import re
import secrets
from time import time
from urllib.parse import urlencode, urlsplit

import jwt
from fastapi import HTTPException, Request
from fastapi.security import HTTPAuthorizationCredentials
from sqlalchemy import update

from app.core.config import settings
from app.core.deps import get_current_user, get_db
from app.core.security import create_access_token
from app.db.tenant import current_tenant, tenant_context
from .models import Connection, audit
from .tools import SCOPES

MANAGE = "/api/v1/ai-operator/suite/connections"


def valid_origin(value):
    if not re.fullmatch(r"https://[a-zA-Z0-9.-]+(:[0-9]+)?", value):
        return False
    try:
        url = urlsplit(value)
        return url.port != 0 and all(re.fullmatch(
            r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label
        ) for label in url.hostname.split("."))
    except ValueError:
        return False


def configured():
    key = settings.MCP_SIGNING_KEY.get_secret_value()
    return (valid_origin(settings.MCP_ISSUER) and valid_origin(settings.MCP_WEB_ORIGIN)
            and len(key.strip()) >= 32 and key not in (settings.SECRET_KEY, settings.REFRESH_SECRET_KEY,
                settings.PLATFORM_SECRET_KEY, settings.TENANT_SECRET_KEY) and bool(settings.MCP_CLIENTS))


def valid_client(client, spec):
    redirect = spec.get("redirect_uri")
    name = spec.get("name")
    companies, scopes = spec.get("companies"), spec.get("scopes")
    secret = spec.get("secret")
    company_pattern = r"(?:legacy|[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}):[1-9][0-9]*"
    if "secret" in spec and (not isinstance(secret, str) or len(secret.strip()) < 32
                             or secret in (settings.MCP_SIGNING_KEY.get_secret_value(),
                                           settings.SECRET_KEY, settings.REFRESH_SECRET_KEY)):
        return False
    return (set(spec) <= {"name", "redirect_uri", "companies", "scopes", "secret"}
            and re.fullmatch(r"[A-Za-z0-9._~-]{1,128}", client)
            and isinstance(name, str) and 0 < len(name.strip()) <= 128
            and isinstance(redirect, str) and len(redirect) <= 1024
            and re.fullmatch(r"https://[A-Za-z0-9.:-]+/[^?#*\\\s]*", redirect)
            and valid_origin("https://" + urlsplit(redirect).netloc)
            and isinstance(companies, list) and bool(companies)
            and all(isinstance(c, str) and re.fullmatch(company_pattern, c) for c in companies)
            and isinstance(scopes, list) and bool(scopes)
            and all(isinstance(s, str) and s in SCOPES for s in scopes))


def resource():
    return settings.MCP_ISSUER + "/mcp"


def client_config(client):
    spec = settings.MCP_CLIENTS.get(client, {})
    if not configured() or not valid_client(client, spec):
        raise HTTPException(400, "Unregistered client")
    return spec


def permitted(spec, company, tenant):
    if f"{tenant or 'legacy'}:{company}" not in spec.get("companies", []):
        raise HTTPException(403, "Connection disabled for this company")


def sign(kind, data, ttl):
    return jwt.encode({**data, "iss": settings.MCP_ISSUER, "aud": resource(), "kind": kind,
                       "jti": secrets.token_urlsafe(24), "exp": int(time()) + ttl},
                      settings.MCP_SIGNING_KEY.get_secret_value(), algorithm="HS256")


def verify(token, kind):
    if not configured() or not isinstance(token, str) or len(token) > 12000:
        raise HTTPException(401)
    try:
        claims = jwt.decode(token, settings.MCP_SIGNING_KEY.get_secret_value(),
                            algorithms=["HS256"], issuer=settings.MCP_ISSUER, audience=resource(),
                            options={"require": ["exp", "jti", "kind"]})
    except jwt.InvalidTokenError:
        raise HTTPException(401) from None
    if claims["kind"] != kind:
        raise HTTPException(401)
    return claims


def start(params):
    client = params.get("client_id", "")
    spec = client_config(client)
    state = params.get("state", "")
    scopes = sorted(set(params.get("scope", " ".join(spec["scopes"])).split()))
    if (params.get("response_type") != "code" or params.get("redirect_uri") != spec["redirect_uri"]
            or params.get("resource") != resource() or params.get("code_challenge_method") != "S256"
            or not re.fullmatch(r"[A-Za-z0-9_-]{43}", params.get("code_challenge", ""))
            or not 1 <= len(state) <= 1024 or not scopes or not set(scopes) <= set(spec["scopes"])):
        raise HTTPException(400, "Invalid authorization request")
    return sign("request", dict(client=client, redirect=spec["redirect_uri"], scopes=scopes,
                                challenge=params["code_challenge"], state=state), 600)


def pack_binding(db):
    from app.business_packs.request_scope import authorization_fingerprint
    from app.ai_agents.security import digest
    scope = db.info.get("business_pack_scope")
    if scope is None:
        return None
    return {"id": scope.context_id, "key": scope.pack_key,
            "proof": digest(authorization_fingerprint(scope))}


def grant_token(grant, tenant, kind, ttl, pack=None):
    return sign(kind, {"sub": grant.id, "tenant": tenant, "v": grant.version,
                       "client": grant.client, "pack": pack}, ttl)


def callback(data, code=None):
    params = {"state": data["state"], "iss": settings.MCP_ISSUER}
    params.update({"code": code} if code else {"error": "access_denied"})
    return data["redirect"] + "?" + urlencode(params)


@contextmanager
def connected(request, token, kind):
    data = verify(token, kind)
    tenant = data["tenant"]
    if current_tenant.get() is not None or (tenant and not settings.TENANT_DATABASES_ENABLED):
        raise HTTPException(401)
    dependency = request.app.dependency_overrides.get(get_db, get_db)
    with tenant_context(tenant) if tenant else nullcontext():
        with contextmanager(dependency)() as db:
            grant = db.get(Connection, data["sub"])
            if (tenant != db.info.get("tenant_uuid") or not grant or grant.revoked
                    or grant.expires <= time() or grant.version != data["v"]
                    or grant.client != data["client"]):
                raise HTTPException(401)
            spec = client_config(grant.client)
            permitted(spec, grant.company_id, tenant)
            if grant.redirect_uri != spec["redirect_uri"] or not set(grant.scopes) <= set(spec["scopes"]):
                raise HTTPException(401)
            db.info["mcp_pack"] = data.get("pack")
            try:
                yield db, grant, spec
            finally:
                db.info.pop("mcp_pack", None)


@contextmanager
def actor(request, db, grant):
    # Re-enter the normal Suite session dependency with only stored selections.
    from datetime import timedelta
    token = create_access_token(grant.user_id, timedelta(seconds=45), session_id=grant.session_id)
    headers = {"authorization": "Bearer " + token, "x-suite-organization": str(grant.company_id),
               "host": "suite-internal"}
    if grant.branch_id:
        headers["x-suite-branch"] = str(grant.branch_id)
    # POST applies the same operational policy as consent. GET would select
    # the broader administrative inspection mode for company administrators.
    from .api import consent, router
    pack = db.info.get("mcp_pack")
    headers["x-suite-expected-pack-realm"] = "pack" if pack else "legacy"
    if pack:
        headers["x-suite-pack-context"] = str(pack["id"])
    route = next(r for r in router.routes if r.endpoint is consent)
    path = MANAGE + "/consent"
    native = Request({**request.scope, "method": "POST", "path": path, "raw_path": path.encode(),
                      "route": route, "endpoint": consent, "path_params": {},
                      "headers": [(k.encode(), v.encode()) for k, v in headers.items()],
                      "query_string": b"", "state": {}})
    creds = HTTPAuthorizationCredentials(scheme="Bearer", credentials=token)
    with contextmanager(get_current_user)(native, creds, db) as user:
        if pack_binding(db) != pack:
            raise HTTPException(403)
        if identity(db, user) != (grant.company_id, grant.branch_id, grant.session_id):
            raise HTTPException(403)
        yield user, headers["authorization"]


def identity(db, user):
    if not user.organization_id or not user._suite_session_id:
        raise HTTPException(403, "Select a company in a signed-in session")
    return user.organization_id, getattr(db.info.get("branch_context"), "branch_id", None), user._suite_session_id


def exchange(request, form):
    kind = {"authorization_code": "code", "refresh_token": "refresh"}.get(form.get("grant_type"))
    if not kind or form.get("resource") != resource():
        raise HTTPException(400)
    with connected(request, form.get("code" if kind == "code" else "refresh_token"), kind) as (db, grant, spec):
        secret = spec.get("secret", "")
        if (form.get("client_id") != grant.client or
                not secrets.compare_digest(secret.encode(), form.get("client_secret", "").encode())):
            raise HTTPException(400)
        if kind == "code":
            verifier = form.get("code_verifier", "")
            if not re.fullmatch(r"[A-Za-z0-9._~-]{43,128}", verifier):
                raise HTTPException(400)
            computed = base64.urlsafe_b64encode(sha256(verifier.encode()).digest()).decode().rstrip("=")
            if (not secrets.compare_digest(computed, grant.challenge)
                    or form.get("redirect_uri") != grant.redirect_uri or grant.version != 0):
                raise HTTPException(400)
        elif "scope" in form and set(form["scope"].split()) != set(grant.scopes):
            raise HTTPException(400)
        # Session checks can commit last-seen timestamps and expire ORM objects.
        # Compare against the version validated before that possible reload.
        original_version = grant.version
        with actor(request, db, grant):
            changed = db.execute(update(Connection).where(
                Connection.id == grant.id, Connection.version == original_version,
                Connection.revoked.is_(None), Connection.expires > int(time())
            ).values(version=Connection.version + 1))
            if changed.rowcount != 1:
                raise HTTPException(400)
            tenant = db.info.get("tenant_uuid")
            remaining = max(1, grant.expires - int(time()))
            ttl = min(600, remaining)
            # Sign the exact version won by this exchange before releasing its lock.
            response = {"access_token": grant_token(grant, tenant, "access", ttl, pack_binding(db)),
                    "token_type": "Bearer", "expires_in": ttl, "scope": " ".join(grant.scopes),
                    "refresh_token": grant_token(grant, tenant, "refresh", remaining, pack_binding(db))}
            audit(db, grant, kind)
            return response
