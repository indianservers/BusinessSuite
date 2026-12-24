import base64
import json
import re
import secrets
from pathlib import Path

import pytest
from fastapi import HTTPException
from app.core.config import settings
from app.suite_mcp import oauth, readiness
from tests.test_suite_mcp import CLIENT, HOST, configured, connect, rpc


@pytest.mark.parametrize("mode", ["basic", "post"])
def test_connector(configured, client, superuser_headers, mode):
    key = secrets.token_urlsafe(40)
    settings.MCP_CLIENTS[CLIENT]["secret"] = key
    settings.MCP_CLIENTS["different-company"] = {**settings.MCP_CLIENTS[CLIENT], "companies": ["legacy:2"]}
    overview = client.get(oauth.MANAGE, headers=superuser_headers)
    assert overview.json()["apps"] == [{"name": "Test", "id": CLIENT, "confidential": True}]
    assert key not in overview.text and "different-company" not in overview.text
    challenge = client.post("/mcp", headers=HOST)
    assert challenge.status_code == 401
    assert challenge.headers["www-authenticate"] == f'Bearer resource_metadata="{settings.MCP_ISSUER}/.well-known/oauth-protected-resource/mcp"'
    meta = client.get("/.well-known/oauth-authorization-server", headers=HOST)
    assert meta.headers["cache-control"] == "no-store"
    assert "client_secret_" + mode in meta.json()["token_endpoint_auth_methods_supported"]
    basic = "Basic " + base64.b64encode(f"{CLIENT}:{key}".encode()).decode()
    auth = {"basic": basic} if mode == "basic" else {"post_secret": key}
    tokens = connect(client, superuser_headers, ["crm.tasks.read"], **auth)
    form = {"resource": oauth.resource(), "grant_type": "refresh_token",
            "refresh_token": tokens["refresh_token"]}
    for header, extra in [("Basic !!!", {}), (basic, {"client_secret": key}),
                          (basic, {"client_id": "another-client"})]:
        assert client.post("/oauth/token", headers={**HOST, "Authorization": header},
                           data={**form, **extra}).status_code == 400
    refreshed = client.post("/oauth/token", headers={**HOST, "Authorization": basic}, data=form)
    assert refreshed.status_code == 200
    token = refreshed.json()["access_token"]
    assert rpc(client, token, "initialize", protocolVersion="2025-11-25").status_code == 200
    assert client.post("/mcp", headers={**HOST, "Authorization": "Bearer " + token},
                       json={"jsonrpc": "2.0", "method": "notifications/initialized"}).status_code == 202
    assert rpc(client, token, "tools/call", name="crm_tasks").json()["result"]["structuredContent"] == {"items": []}


@pytest.mark.parametrize("invalid", [
    {"scopes": "crm.tasks.read"}, {"companies": "legacy:1"}, {"companies": ["legacy:*"]},
    {"scopes": [{}]}, {"redirect_uri": "https://client.example.org/*"},
    {"redirect_uri": "https://client.example.org:99999/return"}, {"secret": ""},
    {"client_secret": "typo"}, {"secret": "short"},
])
def test_invalid_registration(configured, invalid):
    settings.MCP_CLIENTS[CLIENT].update(invalid)
    with pytest.raises(HTTPException):
        oauth.client_config(CLIENT)
    assert readiness.configuration_errors("legacy")


def test_readiness(configured, db, monkeypatch):
    monkeypatch.setattr(settings, "SECURITY_RATE_LIMIT_ENABLED", True)
    assert readiness.configuration_errors("legacy") == []
    assert readiness.schema_errors(db, [readiness.Connection, readiness.Event, readiness.SecurityRateBucket]) == []
    monkeypatch.setattr(settings, "SECURITY_RATE_LIMIT_ENABLED", False)
    assert readiness.configuration_errors("legacy")


def test_proxy_routes():
    root = Path(__file__).resolve().parents[2]
    routes = json.loads((root / "vercel.json").read_text())["rewrites"]
    droplet = root / "deployment" / "digitalocean"
    nginx = (droplet / "nginx.conf").read_text().split("server_name interns.")[0]
    apache = (droplet / "apache/business-suite.conf").read_text().split("<VirtualHost *:443>")[1]
    patterns = [re.search(r"location ~ (\S+) \{", nginx)[1],
                re.search(r'ProxyPassMatch "([^"]+)"', apache)[1]]
    from app.suite_mcp.api import router
    for route in router.routes:
        if route.path.startswith("/api/"):
            continue
        match = next(row for row in routes if row["source"] in (route.path, "/(.*)"))
        assert match["destination"] == {"service": "backend"}
        assert all(re.fullmatch(pattern, route.path) for pattern in patterns)
    assert all(not re.fullmatch(pattern, "/oauth/other") for pattern in patterns)
