"""Selected-pack connection management. Business records require a separate native request."""
from contextlib import contextmanager
from fastapi import HTTPException
from sqlalchemy import Table, event
from sqlalchemy.sql import visitors
from sqlalchemy.sql.elements import TextClause
from sqlalchemy.orm import with_loader_criteria
from app.ai_agents.models import AiAuditLog
from .models import Connection, Event

READS = frozenset({
    "suite_mcp_connections", "suite_mcp_events", "users", "roles", "permissions",
    "ai_usage_limits", "ai_usage_events", "ai_security_settings", "ai_cost_logs",
    "suite_access_policies", "suite_access_memberships", "suite_access_roles",
    "suite_branch_policies", "suite_branch_grants", "role_permissions",
    "suite_service_policies", "companies", "branches",
})


@contextmanager
def restrict_metadata(db, scope):
    def guard(execution):
        if db.info.get("business_pack_scope") is not scope:
            return  # A nested ASGI request owns its own boundary.
        # Restrict the token rotation UPDATE and all connection lookups to the actor.
        if execution.is_update and execution.bind_mapper and execution.bind_mapper.class_ is Connection:
            execution.statement = execution.statement.where(
                Connection.company_id == scope.company_id, Connection.user_id == scope.user_id)
            return
        if not execution.is_select:
            raise HTTPException(403)
        for node in visitors.iterate(execution.statement):
            if isinstance(node, TextClause) or isinstance(node, Table) and node.name not in READS:
                raise HTTPException(403, "Unsupported connection metadata")
        for model in (Connection, Event):
            execution.statement = execution.statement.options(with_loader_criteria(
                model, (model.company_id == scope.company_id) & (model.user_id == scope.user_id),
                include_aliases=True))

    def writes(session, *_):
        if db.info.get("business_pack_scope") is not scope:
            return
        if session.deleted:
            raise HTTPException(403)
        for row in session.new | session.dirty:
            if (type(row) not in (AiAuditLog, Connection, Event)
                    or row.user_id != scope.user_id
                    or getattr(row, "company_id", getattr(row, "organization_id", None)) != scope.company_id
                    or row in session.dirty and type(row) is not Connection):
                raise HTTPException(403, "Unsupported connection metadata write")

    event.listen(db, "do_orm_execute", guard)
    event.listen(db, "before_flush", writes)
    try:
        yield
    finally:
        event.remove(db, "before_flush", writes)
        event.remove(db, "do_orm_execute", guard)
