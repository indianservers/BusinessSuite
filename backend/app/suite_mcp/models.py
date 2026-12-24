from time import time
from uuid import uuid4

from sqlalchemy import Column, Integer, JSON, String, Index

from app.db.base_class import Base


class Connection(Base):
    __tablename__ = "suite_mcp_connections"
    __table_args__ = (Index("ix_mcp_owner", "company_id", "user_id"),)
    id = Column(String(36), primary_key=True, default=lambda: str(uuid4()))
    company_id = Column(Integer, nullable=False)
    branch_id = Column(Integer)
    user_id = Column(Integer, nullable=False)
    session_id = Column(Integer, nullable=False)
    client = Column(String(128), nullable=False)
    redirect_uri = Column(String(1024), nullable=False)
    scopes = Column(JSON, nullable=False)
    challenge = Column(String(43), nullable=False)
    version = Column(Integer, nullable=False, default=0)
    expires = Column(Integer, nullable=False)
    revoked = Column(Integer)


class Event(Base):
    __tablename__ = "suite_mcp_events"
    id = Column(String(36), primary_key=True, default=lambda: str(uuid4()))
    company_id = Column(Integer, nullable=False)
    user_id = Column(Integer, nullable=False)
    client = Column(String(128), nullable=False)
    connection_id = Column(String(36), nullable=False, index=True)
    timestamp = Column(Integer, nullable=False, default=lambda: int(time()))
    action = Column(String(64), nullable=False)
    outcome = Column(String(16), nullable=False)
    count = Column(Integer)


def audit(db, grant, action, outcome="allowed", count=None):
    db.add(Event(company_id=grant.company_id, user_id=grant.user_id, client=grant.client,
                 connection_id=grant.id, action=action, outcome=outcome, count=count))
    db.commit()


if __name__ == "__main__":
    from app.db.session import SessionLocal
    from app.db.tenant import tenant_context
    from contextlib import nullcontext
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument("--database", required=True, help="legacy or tenant UUID")
    target = parser.parse_args().database
    with nullcontext() if target == "legacy" else tenant_context(target):
        with SessionLocal() as db:
            Base.metadata.create_all(db.get_bind(), tables=[Connection.__table__, Event.__table__])
