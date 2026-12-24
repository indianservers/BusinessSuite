import re
"""Route and permission discovery. The frontend never maintains a module list."""

from collections import defaultdict
from functools import lru_cache
from app.models.user import Permission, Role

ROUTES = {}
ENDPOINT_MODULES = {}
MODULES = {}
MODULE_PERMISSIONS = defaultdict(set)
MODULE_PERMISSIONS["ai"].update({"ai_assistant", "settings_view", "settings_manage"})
ALIASES = {
    'industry_packs': 'crm',
    "pms": "project_management",
    "ai_agents": "ai",
    "ai_copilot": "ai",
    "admin_security": "security",
    "customization": "customization",
    "business_os": "business_os",
    "saas": "saas",
    "scheduling": "scheduling",
    "approval_os": "approvals",
    "workflow_engine": "automation",
    "logs": "audit",
}
PATHS = {
    "power_apps": "/power-apps",
    "project_management": "/pms",
    "ai": "/ai/copilot",
    "forms": "/pms/forms",
    "automation": "/admin/automation",
    "communication": "/admin/communication",
    "security": "/admin/security",
    "customization": "/admin/customization",
    "saas": "/admin/company-settings",
    "business_os": "/business-os",
    "interns_hub": "/hrms/interns",
    "audit": "/hrms/logs",
    "approvals": "/hrms/approvals",
    "scheduling": "/crm/calendar",
}
LABELS = {
    "power_apps": "Power Apps",
    "project_management": "PMS",
    "srm": "Sales & Inventory",
    "fam": "Finance & Accounting",
    "hrms": "HRMS",
    "crm": "CRM",
    "ai": "AI Assistant",
    "interns_hub": "Intern Management",
    "business_os": "Business OS",
    "saas": "System Settings",
    "security": "Security & Administration",
}
NAVIGATION_PATHS = {
    "security": [
        "/admin/security",
        "/admin/profiles",
        "/admin/roles",
        "/admin/field-security",
        "/admin/record-sharing",
        "/admin/data-sharing",
        "/admin/ip-restrictions",
        "/admin/audit-logs",
        "/admin/import",
        "/admin/duplicates",
        "/admin/export-control",
        "/admin/backups",
        "/admin/compliance",
        "/admin/data-retention",
    ],
    "saas": [
        "/mobile",
        "/developer",
        "/marketplace",
        "/admin/sandbox",
        "/admin/company-settings",
        "/admin/feature-flags",
        "/admin/subscription",
        "/admin/usage",
    ],
    "business_os": ["/business-os", "/admin/business-os"],
    "ai": ["/ai", "/ai-agents"],
    "forms": ["/pms/forms", "/crm/forms", "/hrms/forms", "/srm/forms", "/fam/forms"],
}
ACTIONS = [
    "view",
    "create",
    "edit",
    "delete",
    "approve",
    "export",
    "assign",
    "configure",
    "manage_users",
]
SCOPES = ["own", "assigned", "team", "department", "branch", "organization"]


def key_for_source(source, default=None):
    if source.startswith("app.forms."):
        return "forms"
    if source in {
        "app.shared.import_api",
        "app.shared.accounting_sync.api",
        "app.shared.workspace_management.api",
        "app.shared.payment_requests",
        "app.shared.plan_api",
        "app.shared.record_360",
        "app.shared.record_templates",
        "app.access.api",
        "app.access.control",
        "app.shared.data_transfer", "app.shared.api", "app.shared.catalog", "app.shared.follow_ups", "app.shared.communication.gateway", "app.enterprise.api", "app.ai_agents.security_api",
        "app.common.profile_api",
        "app.api.v1.auth",
        "app.api.v1.users",
        "app.api.v1.notifications",
        "app.api.v1.scheduled_jobs",
    }:
        return None
    if "interns_hub" in source:
        return "interns_hub"
    if default:
        return default
    bits = source.split(".")
    key = bits[2] if bits[1] == "apps" else bits[-1]
    if "ai_agents" in source:
        key = "ai"
    return ALIASES.get(key, key)


def register_routes(router, source, default=None):
    key = key_for_source(source, default)
    if not key:
        return
    MODULES.setdefault(
        key,
        {
            "key": key,
            "label": LABELS.get(key, key.replace("_", " ").title()),
            "route": PATHS.get(key, "/" + key),
            "sources": [],
        },
    )
    if source not in MODULES[key]["sources"]:
        MODULES[key]["sources"].append(source)

    def walk(routes, prefix=""):
        for route in routes:
            if hasattr(route, "original_router"):
                yield from walk(
                    route.original_router.routes, prefix + route.include_context.prefix
                )
            else:
                yield prefix, route

    for prefix, route in walk(router.routes):

        def collect(dependant):
            names = getattr(getattr(dependant, "call", None), "permissions", None)
            if isinstance(names, set):
                MODULE_PERMISSIONS[key].update(names)
            for child in getattr(dependant, "dependencies", []):
                collect(child)

        collect(getattr(route, "dependant", None))
        for method in getattr(route, "methods", []):
            ROUTES[(id(route.endpoint), prefix + route.path, method)] = key
            ENDPOINT_MODULES[id(route.endpoint)] = key


def request_module(request):
    if request.url.path=="/api/v1/ai-operator/suite" or request.url.path.startswith("/api/v1/ai-operator/suite/"):
        # Suite handlers authorize AI access and each selected native module.
        # Legacy PMS operator/workbench routes retain their registered module.
        return "ai"
    if request.url.path.startswith("/api/v1/files-storage/notes/"):
        # Each Notes handler checks its body/query-selected source module's
        # export permission, personal connection ownership and company scope.
        return None
    if request.url.path.startswith("/api/v1/imports/sample-data/"):
        # Company administration; the endpoint checks approval, membership and
        # the current application grants before creating any sample records.
        return None
    if request.url.path.startswith("/api/v1/imports/"):
        source = request.url.path.split("/")[4]
        return {"pms": "project_management", "crm": "crm", "srm": "srm", "hrms": "hrms", "fam": "fam"}.get(source)
    if request.url.path.startswith("/api/v1/accounting-sync/"):
        path = request.url.path.removeprefix("/api/v1/accounting-sync/")
        if path.startswith("customer-360/") or path in {"invoices", "report-sources", "daily-sales"}:
            source = request.query_params.get("source", "crm" if path.startswith("customer-360/") else "srm")
            return source if source in {"crm", "srm"} else None
        return "fam"
    if request.url.path.startswith("/api/v1/pipeline-workspaces/"):
        source = request.url.path.split("/")[4]
        return source if source in {"crm", "srm", "hrms", "project_management"} else None
    if request.url.path.startswith("/api/v1/scheduling/"):
        source = request.url.path.split("/")[4]
        return {"crm": "crm", "srm": "srm", "inventory": "srm", "hrms": "hrms", "fam": "fam"}.get(source)
    if request.url.path.startswith("/api/v1/master-data/"):
        source = request.query_params.get("source", "crm")
        return source if source in {"crm", "srm", "project_management", "hrms"} else None
    if request.url.path.startswith("/api/v1/catalog/"):
        return {"pms": "project_management", "crm": "crm", "srm": "srm"}.get(request.query_params.get("source", "crm"))
    if request.url.path == "/api/v1/customer-plans" or request.url.path.startswith("/api/v1/customer-plans/"):
        return {"pms": "project_management", "crm": "crm", "srm": "srm"}.get(request.query_params.get("source", "srm"))
    route = request.scope.get("route")
    if not route:
        return None
    path = route.path.removeprefix("/api/v1")
    return ROUTES.get(
        (id(route.endpoint), path, request.method)
    ) or ENDPOINT_MODULES.get(id(route.endpoint))


def permission_module(permission):
    name = permission.name if hasattr(permission, "name") else str(permission)
    module = getattr(permission, "module", "") or ""
    for prefix, key in [
        ("power_apps_", "power_apps"),
        ("pms_", "project_management"),
        ("crm_", "crm"),
        ("srm_", "srm"),
        ("fam_", "fam"),
        ("intern_", "interns_hub"),
        ("interns_", "interns_hub"),
        ("ai_", "ai"),
        ("admin_", "security"),
        ("communication_", "communication"),
        ("automation_", "automation"),
        ("analytics_", "analytics"),
        ("saas_", "saas"),
    ]:
        if name.startswith(prefix):
            return key
    if name.startswith("forms_") or module == "forms":
        return "forms"
    return ALIASES.get(module, module) if module in MODULES else "hrms"


def permission_objects(user):
    selected = getattr(user, "_suite_permission_objects", None)
    if selected is not None:
        return selected
    if user and not user.is_superuser:
        from sqlalchemy.orm import object_session
        from sqlalchemy.orm.exc import UnmappedInstanceError

        try:
            db = object_session(user)
        except UnmappedInstanceError:
            db = None
        if db:
            from app.access.service import policy_for, primary_company, resolved_grants

            policy = policy_for(
                db,
                user,
                getattr(user, "organization_id", None) or primary_company(user),
            )
            if policy:
                if policy.status != "active":
                    return []
                from app.access.service import effective_objects

                return effective_objects(
                    db,
                    resolved_grants(db, policy),
                    getattr(user, "_suite_current_module", None),
                )
    return user.role.permissions if user and user.role else []


def permission_names(user):
    return {p.name for p in permission_objects(user)}


def action_for(request):
    path = request.url.path.lower()
    if request.method == "POST" and re.fullmatch(r"/api/v1/ai-operator/suite/connections/(consent|proposals|[a-f0-9]{32}/revoke)", path):
        # Personal OAuth consent never grants business create/edit permission.
        return "view"
    if request.method == "PUT" and path.startswith("/api/v1/project-management/desktop-sync/notes/"):
        return "view"  # The versioned command authorizes create, edit or trash in the handler.
    if request.method == "POST" and path in {"/api/v1/project-management/note-actions/bulk", "/api/v1/project-management/note-actions/undo"}:
        return "view"  # The command body is authorized by the notes endpoint.
    if request.method == "POST" and path.startswith("/api/v1/project-management/notes/") and path.endswith("/restore"):
        return "delete"
    if request.method == "POST" and path.startswith("/api/v1/project-management/note-folders/") and path.endswith("/move"):
        return "edit"
    if (request.method == "POST" and path in {"/api/v1/crm/lead-management/bulk/apply", "/api/v1/crm/lead-management/bulk/preview"}) or (request.method == "PATCH" and re.fullmatch(r"/api/v1/crm/lead-management/leads/\d+", path)):
        return "view"  # Lead patches enforce edit/assign/delete from their body.
    if request.method == "POST" and re.fullmatch(r"/api/v1/crm/deal-workspace/\d+/close",path):
        return "edit"
    if path.startswith("/api/v1/project-management/notes/") and ((request.method in {"POST","DELETE"} and "/shares" in path) or (request.method=="PUT" and path.endswith("/visibility"))):
        return "assign"
    if request.method == "POST" and re.fullmatch(r"/api/v1/project-management/work/submissions/\d+/review",path):
        return "approve"
    # Reordering or arranging existing work is an edit, even when command routes use POST.
    if request.method == "POST" and path.startswith("/api/v1/project-management/") and path.endswith(("/arrange", "/reorder", "/reorder-tasks", "/move-to-sprint", "/remove-from-sprint")):
        return "edit"
    # The follow-up action body selects edit or assignment; its endpoint checks both.
    if request.method == "POST" and path.startswith("/api/v1/follow-ups/") and path.endswith("/actions"):
        return "view"
    # A receipt acknowledgement is an owner-scoped edit, not an assignment.
    if path.startswith("/api/v1/assets/assignments/") and path.endswith("/acknowledge") and request.method == "PUT":
        return "edit"
    # Guided payroll authorizes its body action in the endpoint: review is edit;
    # approval, locking, file preparation and reconciliation require approve.
    if request.method == "POST" and path.startswith("/api/v1/payroll/runs/") and path.endswith("/guided"):
        return "view"
    if request.method == "POST" and path.startswith("/api/v1/master-data/") and (path.endswith("/bulk") or path.endswith("/prepare-greeting")):
        return "edit"
    if path == "/api/v1/crm/deal-workspace/grid/archive":
        return "delete"
    if path.startswith("/api/v1/catalog/") and path.endswith("/archive"):
        return "edit"
    if (
        any(word in path for word in ("export", "/download", "/pdf", "/excel"))
        and "preview" not in path
        and "import" not in path
    ):
        return "export"
    if request.method=='POST' and (path=='/api/v1/ai-operator/suite/agents/library/preview' or re.fullmatch(r'/api/v1/ai-operator/suite/agents/library/\d+/(?:publish|discard-preview|revoke)',path)):
        return 'configure'
    if path.startswith('/api/v1/ai-operator/suite/providers/') and request.method in {'PUT','POST'}:
        return 'configure'
    if request.method in {"GET", "HEAD", "OPTIONS"}:
        return "view"
    if path.startswith("/api/v1/employees/workbench/"):
        if path.endswith("/approvals/decide"):
            return "approve"
        if path.endswith("/preview"):
            return "view"
        if path.endswith(("/actions", "/correct", "/complete", "/onboarding-template", "/apply")):
            return "edit"
    if path in {"/api/v1/power-apps/automations/intelligence/analyze", "/api/v1/power-apps/automations/intelligence/review", "/api/v1/power-apps/automations/portable/prepare"}:
        return "view"
    if path.startswith('/api/v1/power-apps/approvals/'):
        if path.endswith('/decisions'):return 'approve'
        if path.endswith(('/activate','/disable')):return 'configure'
        if path.endswith(('/reassign','/resolve')) or '/delegations' in path:return 'assign'
    if path.startswith("/api/v1/power-apps/automations/") and path.endswith(("/archive", "/unarchive")):
        return "edit"
    if path.startswith("/api/v1/power-apps/") and ("/runtime/" in path or "/triggers/" in path or path.endswith(("/publish", "/runtime-limits"))):
        return "view" if path.endswith("/validate") else "configure"
    if path.startswith("/api/v1/power-apps/executions/") or (path.startswith("/api/v1/power-apps/automations/") and path.endswith("/execute")):
        return "create"
    # Personal chat state never edits another person's message or conversation.
    chat_base = r"/api/v1/(?:collaboration|project-management)/workspaces/\d+/chat/conversations/\d+"
    if request.method == "PUT":
        if re.fullmatch(chat_base + r"/(?:presence|preferences|mute|read)", path):
            return "view"
        if re.fullmatch(chat_base + r"/draft", path):
            return "create"
        if re.fullmatch(chat_base + r"/messages/\d+/saved", path):
            return "view"
        if re.fullmatch(chat_base + r"/messages/\d+/reactions/[^/]+", path):
            return "create"
    segments = set(path.split("/"))
    if segments.intersection({"roles", "permissions", "users", "user-access"}):
        return "manage_users"
    if segments.intersection(
        {
            "settings",
            "config",
            "configuration",
            "password-policies",
            "company",
            "branches",
            "departments",
            "designations",
            "security-settings",
        }
    ):
        return "configure"
    if any(
        word in path
        for word in ("/approve", "/reject", "/post", "/reconcile", "/pay", "/run")
    ):
        return "approve"
    if any(word in path for word in ("/assign", "/members", "/invite")):
        return "assign"
    if request.method == "DELETE":
        return "delete"
    if any(word in path for word in ("/search", "/preview", "/simulate", "/validate")):
        return "view"
    return "create" if request.method == "POST" else "edit"


def action_permissions(names, tier):
    if tier == "admin":
        return names
    # Workflow editing presets do not confer platform administration or runtime powers.
    power_admin_permissions = {"power_apps_manage_environment", "power_apps_manage_credentials", "power_apps_publish", "power_apps_execute", "power_apps_approval_decide", "power_apps_approval_manage", "power_apps_approval_delegate", "power_apps_approval_audit", "power_apps_approval_export"}
    names = [name for name in names if name not in power_admin_permissions]
    forbidden = (
        "admin",
        "delete",
        "approve",
        "payroll_run",
        "settings_manage",
        "manage_users",
        "post",
        "reconcile",
        "roles_manage",
        "security_manage",
    )
    if tier == "viewer":
        return [
            n
            for n in names
            if n == "ai_assistant"
            or any(word in n for word in ("view", "read", "search"))
        ]
    if tier == "contributor":
        return [
            n
            for n in names
            if not any(word in n for word in forbidden)
            and (
                any(
                    word in n
                    for word in (
                        "view",
                        "read",
                        "create",
                        "edit",
                        "update",
                        "submit",
                        "comment",
                        "upload",
                        "log_time",
                    )
                )
                or n
                in {"pms_manage_tasks", "crm_leads_manage", "crm_activities_manage"}
            )
        ]
    return [n for n in names if not any(word in n for word in forbidden)]


def module_actions(key):
    # Registered route definitions are process metadata, not user grants. Key by
    # their actual contents so registrations/replacements/removals take effect
    # immediately without caching authorization or database permissions.
    routes = tuple((path, method) for (_, path, method), module in ROUTES.items() if module == key)
    return list(_route_actions(routes))


@lru_cache(maxsize=128)
def _route_actions(routes):
    from types import SimpleNamespace

    supported = {
        action_for(SimpleNamespace(method=method, url=SimpleNamespace(path=path)))
        for path, method in routes
    }
    return tuple(action for action in ACTIONS if action in supported)


def catalog(db):
    cached = db.info.get("suite_access_catalog")
    if cached is not None:
        return cached
    from app.module_registry import APP_MODULES, get_installed_app_keys
    from app.access.models import AccessRole

    all_permissions = (
        db.query(Permission).order_by(Permission.module, Permission.name).all()
    )
    grouped = defaultdict(list)
    for p in all_permissions:
        grouped[permission_module(p)].append(
            {"name": p.name, "description": p.description or p.name, "group": p.module}
        )
    modules = []
    for key, app in APP_MODULES.items():
        MODULES.setdefault(
            key,
            {
                "key": key,
                "label": app.label,
                "route": PATHS.get(key, "/" + key),
                "sources": list(app.router_modules),
            },
        )
    for key, meta in MODULES.items():
        present = {p["name"] for p in grouped[key]}
        for p in all_permissions:
            if p.name in MODULE_PERMISSIONS[key] and p.name not in present:
                grouped[key].append(
                    {
                        "name": p.name,
                        "description": p.description or p.name,
                        "group": p.module,
                    }
                )
        installed = key not in APP_MODULES or key in get_installed_app_keys()
        modules.append(
            {
                **meta,
                "navigationPaths": NAVIGATION_PATHS.get(key, [meta["route"]]),
                "installed": installed,
                "permissions": grouped[key],
                "actions": module_actions(key),
                "scopes": SCOPES,
                "routeCount": sum(1 for value in ROUTES.values() if value == key),
            }
        )
    db.info["suite_access_catalog"] = modules
    return modules


def preset(module, tier, permissions):
    actions = {
        "viewer": ["view"],
        "contributor": ["view", "create", "edit"],
        "editor": ["view", "create", "edit", "export"],
        "manager": ["view", "create", "edit", "delete", "approve", "export", "assign"],
        "admin": ACTIONS,
    }[tier]
    names = action_permissions(
        [p["name"] for p in permissions], "admin" if tier == "manager" else tier
    )
    return {
        "enabled": True,
        "role": tier,
        "roleId": None,
        "permissions": names,
        "actions": [action for action in actions if action in module_actions(module)],
        "scope": "organization" if tier == "admin" else "own",
    }
