from typing import Generator, Optional
from datetime import datetime, timezone, timedelta
from fastapi import Depends, HTTPException, status, Request
from fastapi.security import HTTPBearer, HTTPAuthorizationCredentials
from sqlalchemy.orm import Session
from app.db.session import SessionLocal
from app.core.security import verify_access_token
from app.models.user import User, UserSession

security = HTTPBearer(auto_error=False)


def token_record_id(value) -> int:
    """Validate signed claims before using them as database identifiers."""
    if not isinstance(value, (str, int)) or isinstance(value, bool):
        raise HTTPException(401, "Invalid token payload")
    text = str(value)
    if not text.isascii() or not text.isdecimal() or len(text) > 19:
        raise HTTPException(401, "Invalid token payload")
    result = int(text)
    if result <= 0 or result > 9223372036854775807:
        raise HTTPException(401, "Invalid token payload")
    return result


def get_db() -> Generator:
    db = SessionLocal()
    db.info["security_http_timeout"] = True
    try:
        yield db
    except BaseException:
        db.rollback()
        raise
    finally:
        db.close()


def get_current_user(
    request: Request,
    credentials: HTTPAuthorizationCredentials = Depends(security),
    db: Session = Depends(get_db),
) -> User:
    if credentials is None:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Not authenticated")
    token = credentials.credentials
    payload = verify_access_token(token)
    if not payload:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid or expired access token",
            headers={"WWW-Authenticate": "Bearer"},
        )
    if payload.get("tenant") != db.info.get("tenant_uuid"):
        raise HTTPException(401,"Session is not valid for this company database")
    if payload.get("portal") == "interns_hub" and not request.url.path.startswith("/api/v1/interns-hub/"):
        raise HTTPException(status_code=403, detail="Intern session is restricted to Interns Hub")
    user_id = payload.get("sub")
    if not user_id:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Invalid token payload")

    user = db.query(User).filter(User.id == token_record_id(user_id)).first()
    if not user:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="User not found")
    if not user.is_active:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Inactive user account")
    employee=getattr(user,'employee',None)
    is_intern=(user.role and user.role.name.lower()=='intern') or (employee and (employee.employment_type or '').lower()=='intern')
    if is_intern and not request.url.path.startswith(('/api/v1/interns-hub/', '/api/v1/access/settings')) and request.url.path not in {'/api/v1/auth/sessions/me', '/api/v1/auth/sessions/me/revoke-others', '/api/v1/auth/change-password'}:
        from app.access.service import policy_for, primary_company, resolved_grants
        from app.access.catalog import request_module
        intern_policy = policy_for(db, user, primary_company(user))
        grants = resolved_grants(db, intern_policy) if intern_policy else {}
        pms = grants.get("project_management", {})
        allowed = intern_policy and intern_policy.status == "active" and pms.get("enabled") and pms.get("scope") in {"own", "assigned"} and (request_module(request) == "project_management" or request.url.path in {"/api/v1/auth/me", "/api/v1/auth/logout", "/api/v1/access/me"})
        if not allowed:
            raise HTTPException(403,'Intern accounts are restricted to Interns Hub unless explicitly assigned restricted PMS access')
    session_id = payload.get("sid")
    if session_id:
        session = db.query(UserSession).filter(UserSession.id == token_record_id(session_id), UserSession.user_id == user.id).first()
        expires_at = session.expires_at if session else None
        if expires_at and expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        if not session or (session.status or "").lower() != "active" or (expires_at and expires_at <= datetime.now(timezone.utc)):
            raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="Session revoked or expired")
        last_seen = session.last_seen_at
        if last_seen and last_seen.tzinfo is None:
            last_seen = last_seen.replace(tzinfo=timezone.utc)
        now = datetime.now(timezone.utc)
        # Recheck revocation on every call, without turning every read into a
        # contending write on the same session row.
        if last_seen is None or last_seen <= now-timedelta(minutes=5):
            session.last_seen_at = now
            db.commit()
    from contextlib import ExitStack
    from app.core.audit_context import set_audit_actor
    from app.access.service import bind_authorization
    from app.core.tenant_boundary import install as install_boundary
    from app.shared.tenancy import install as install_service_tenancy
    from app.core.request_limits import enforce_actor
    from app.access.catalog import request_module
    from app.ai_agents.security import bind_http
    user._suite_session_id = token_record_id(session_id) if session_id else None
    set_audit_actor(user)
    with ExitStack() as stack:
        previous_write = db.info.get("security_write_request")
        db.info["security_write_request"] = request.method not in {"GET", "HEAD", "OPTIONS"}
        def restore_write():
            if previous_write is None:
                db.info.pop("security_write_request", None)
            else:
                db.info["security_write_request"] = previous_write
        stack.callback(restore_write)
        stack.callback(bind_authorization(db, user, request))
        previous_admin_read = db.info.get('admin_read_company')
        if getattr(user, '_suite_admin_read', False):
            db.info['admin_read_company'] = user.organization_id
        else:
            db.info.pop('admin_read_company', None)
        def restore_admin_read():
            if previous_admin_read is None:
                db.info.pop('admin_read_company', None)
            else:
                db.info['admin_read_company'] = previous_admin_read
        stack.callback(restore_admin_read)
        from app.core.tenant_boundary import company_ids
        from app.business_packs.request_scope import RouteKind, classify_route, bind_request_scope, authorization_fingerprint
        route_kind = classify_route(request.method, request.url.path)
        own_account = route_kind is RouteKind.PERSONAL
        context = None
        if not own_account or company_ids(db, user):
            definition_administration = False
            company_read = bool(getattr(user, '_suite_admin_read', False)) and not request.url.path.startswith(('/api/v1/access/', '/api/v1/auth/', '/api/v1/branches', '/api/v1/company/'))
            stack.callback(install_boundary(db, user, user.organization_id, enforce_superuser_company=company_read))
            from app.branches.service import context as branch_context
            from app.branches.boundary import install as install_branch_boundary
            branch_discovery = route_kind is not RouteKind.OPERATIONAL
            branch_selection = request.headers.get("X-Suite-Branch") if request.url.path == '/api/v1/access/setup' else None if branch_discovery else request.headers.get("X-Suite-Branch")
            if (route_kind is RouteKind.CONTROL
                    and request.method in {'POST', 'PUT', 'PATCH', 'DELETE'}
                    and request.url.path.startswith('/api/v1/company/')):
                # Definition writes retain their native destination branch;
                # treating them as discovery hid newly created branches.
                branch_selection = request.headers.get('X-Suite-Branch')
                from app.branches.service import definition_target_branch
                definition_branch = definition_target_branch(request)
                definition_administration = definition_branch is not None
                branch_selection = definition_branch or branch_selection
            if route_kind is RouteKind.CONTROL:
                from app.business_packs.control_target import addressed_branch
                pack_control_branch = addressed_branch(db, user, request)
                if pack_control_branch is not None:
                    branch_selection = str(pack_control_branch)
            if request.url.path.endswith(("/settings/defaults/effective", "/settings/business-profile/effective")):
                branch_selection = request.headers.get("X-Suite-Branch")
            if request.url.path.endswith(("/settings/defaults/configuration", "/settings/business-profile/configuration")) and request.query_params.get("branch_id"):
                branch_selection = request.query_params["branch_id"]
            if branch_selection is None and getattr(user, '_suite_admin_read', False):
                branch_selection = 'all'
            try:
                context = (branch_context(db, user, user.organization_id, branch_selection, definition_administration=True)
                           if definition_administration else branch_context(db, user, user.organization_id, branch_selection))
            except HTTPException as error:
                if request.url.path != '/api/v1/access/setup' or error.status_code not in {403, 404}:
                    raise
                # The repair checklist remains reachable when a remembered
                # branch was removed; it still resolves only this company.
                context = branch_context(db, user, user.organization_id, None)
            stack.callback(install_branch_boundary(db, user, context, identity_administration=request.url.path.startswith(("/api/v1/access/", "/api/v1/auth/users", "/api/v1/employees/accounts"))))
            previous_branch = getattr(user, "_suite_branch_id", None)
            user._suite_branch_id = context.branch_id or ("all" if context.all_branches else None)
            stack.callback(lambda: setattr(user, "_suite_branch_id", previous_branch))
        stack.callback(install_service_tenancy(db, user.organization_id, request_module(request)))
        request.state.observed_company_id = user.organization_id
        set_audit_actor(user)
        stack.callback(enforce_actor(request, user))
        previous = db.info.get("shared_actor")
        db.info["shared_actor"] = (user.id, user.organization_id)
        def restore_actor():
            if previous is None:
                db.info.pop("shared_actor", None)
            else:
                db.info["shared_actor"] = previous
        stack.callback(restore_actor)
        set_audit_actor(user)
        # Resolve raw selectors only after native company/branch authority is
        # bound. Identity and audited administration stay independently native.
        from app.business_packs.common_binding import request_binding as core_request_binding, bind_core_request, authorization_fingerprint as core_fingerprint
        core_binding = core_request_binding(user, request)
        common_core = None
        if core_binding is not None:
            stack.enter_context(bind_core_request(db, core_binding))
            pack_scope = None
        else:
            pack_scope = stack.enter_context(bind_request_scope(db, user, request, context))
        stack.callback(bind_http(db, user, request, payload))
        from app.access.setup import enforce_setup
        enforce_setup(db, user, request)
        from app.business_packs.legacy_boundary import protect_branch_ownership, install as install_legacy_exclusion
        if (core_binding is None and route_kind is not RouteKind.PERSONAL
                and not (route_kind is RouteKind.CONTROL and request.method in {'GET', 'HEAD', 'OPTIONS'})
                and type(user.organization_id) is int and user.organization_id > 0):
            stack.callback(protect_branch_ownership(db, user.organization_id))
        if core_binding is not None:
            from app.business_packs.common_core import resolve_request as resolve_common_core, install as install_common_core
            common_core = resolve_common_core(db, user, request, context, core_binding)
            if common_core is None:
                raise HTTPException(403, 'The native Core purpose has no matching operation adapter')
            stack.callback(install_common_core(db, user, common_core))
        elif pack_scope is not None:
            from app.business_packs.request_operations import authorize_request
            from app.business_packs.native_policy import native_srm_policy
            from app.business_packs.boundary import install as install_pack_boundary
            operation = authorize_request(db, user, request, pack_scope)
            if operation["adapter"] == "connection_metadata":
                from app.suite_mcp.metadata import restrict_metadata
                stack.enter_context(restrict_metadata(db, pack_scope))
            else:
                stack.callback(install_pack_boundary(db, pack_scope, policy=native_srm_policy(pack_scope.pack_key).policy))
        elif route_kind is RouteKind.OPERATIONAL:
            stack.callback(install_legacy_exclusion(db, user, user.organization_id))
        # Capture the resolved realm and native authority, never a caller label.
        if request.headers.get("x-suite-sync") == "1":
            from app.core.middleware.record_sync import digest
            realm = (core_fingerprint(core_binding), common_core.native_authority) if common_core is not None else authorization_fingerprint(pack_scope)
            request.state.record_sync_scope = digest([
                db.info.get("tenant_uuid"),
                user.id, user.organization_id, user.is_superuser, user.role_id, user.role.name if user.role else None,
                getattr(user, "_suite_session_id", None), getattr(user, "_suite_policy_version", None),
                getattr(user, "_suite_grants", None),
                sorted(p.name for p in (user.role.permissions if user.role else [])),
                getattr(user, "_suite_branch_id", None), sorted(context.allowed) if context else [],
                sorted(context.writable) if context else [], realm,
            ])
        yield user



def get_current_active_superuser(current_user: User = Depends(get_current_user)) -> User:
    if not current_user.is_superuser:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="Superuser privileges required")
    return current_user


class RequirePermission:
    """Dependency factory for RBAC permission checks."""

    def __init__(self, *permissions: str):
        self.permissions = set(permissions)

    def __call__(self, current_user: User = Depends(get_current_user)) -> User:
        if current_user.is_superuser or getattr(current_user, '_suite_admin_read', False):
            return current_user
        from app.access.catalog import permission_names
        user_permissions = permission_names(current_user)
        if not self.permissions.intersection(user_permissions):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Required permissions: {', '.join(self.permissions)}",
            )
        return current_user


def require_roles(*roles: str):
    def checker(current_user: User = Depends(get_current_user)) -> User:
        if current_user.is_superuser or getattr(current_user, '_suite_admin_read', False):
            return current_user
        user_role = current_user.role.name if current_user.role else None
        if user_role not in roles:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail=f"Required role(s): {', '.join(roles)}",
            )
        return current_user
    return checker
