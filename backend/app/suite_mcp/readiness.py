"""Read-only deployment checks. Never print credentials, URLs or connection data."""
import argparse
from contextlib import nullcontext

from sqlalchemy import inspect

from app.core.config import settings
from app.db.tenant import tenant_context
from app.models.security_boundary import SecurityRateBucket
from . import oauth
from .models import Connection, Event


def configuration_errors(database):
    errors = []
    if not oauth.configured():
        errors.append("Check HTTPS origins, independent signing key and client registration.")
    if not settings.SECURITY_RATE_LIMIT_ENABLED:
        errors.append("Enable security rate limits.")
    if database != "legacy" and not settings.TENANT_DATABASES_ENABLED:
        errors.append("Tenant routing is disabled.")
    matched = False
    secrets = set()
    for number, (client, spec) in enumerate(settings.MCP_CLIENTS.items(), 1):
        if not oauth.valid_client(client, spec):
            errors.append(f"Invalid registration at position {number}. Check client, callback, companies, scopes and secret.")
            continue
        if "secret" in spec:
            if spec["secret"] in secrets:
                errors.append("Use a distinct secret per confidential client.")
            secrets.add(spec["secret"])
        matched |= any(company.split(":")[0] == database for company in spec["companies"])
    if not matched:
        errors.append("No valid registration targets this database.")
    return errors


def schema_errors(db, models):
    inspector = inspect(db.connection())
    errors = []
    for model in models:
        table = model.__table__
        if not inspector.has_table(table.name):
            errors.append(f"Missing table {table.name}.")
            continue
        columns = {c["name"] for c in inspector.get_columns(table.name)}
        primary = inspector.get_pk_constraint(table.name)["constrained_columns"]
        if not set(table.columns.keys()) <= columns or list(table.primary_key.columns.keys()) != primary:
            errors.append(f"Check columns and primary key on {table.name}.")
    return errors


def check(database):
    errors = configuration_errors(database)
    if errors:
        return errors
    from app.db.session import ControlSessionLocal, SessionLocal
    with ControlSessionLocal() as control:
        errors.extend(schema_errors(control, [SecurityRateBucket]))
    with nullcontext() if database == "legacy" else tenant_context(database):
        with SessionLocal() as db:
            if (db.info.get("tenant_uuid") or "legacy") != database:
                return ["Database identity mismatch."]
            errors.extend(schema_errors(db, [Connection, Event, SecurityRateBucket]))
    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--database", required=True, help="legacy or tenant UUID")
    args = parser.parse_args()
    try:
        errors = check(args.database)
    except Exception:
        errors = ["Could not verify database routing and schema. Check deployment settings and permissions."]
    for error in errors:
        print("FAIL", error)
    if errors:
        return 1
    print("PASS  MCP configuration and required tables verified. Hosted client testing remains separate.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
