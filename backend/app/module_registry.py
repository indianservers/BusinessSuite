from __future__ import annotations

from dataclasses import dataclass
from importlib import import_module
from typing import Iterable

from fastapi import APIRouter

from app.core.config import settings


@dataclass(frozen=True)
class AppModule:
    key: str
    label: str
    router_modules: tuple[str, ...] = ()
    model_modules: tuple[str, ...] = ()
    seed_module: str | None = None
    shared_services: bool = True
    service_registration: str | None = None


COMMON_ROUTER_MODULES = (
    "app.shared.workspace_management.api",
    'app.apps.industry_packs.api',
    "app.shared.pipeline_workspace",
    "app.shared.import_api",
    "app.shared.accounting_sync.api",
    "app.shared.payment_requests",
    "app.shared.master_data",
    "app.branches.api",
    "app.shared.data_transfer",
    "app.services.metrics.api",
    "app.apps.power_apps.integrations.api",
    "app.apps.power_apps.approvals.api",
    "app.apps.power_apps.telegram_api",
    "app.apps.power_apps.runtime_api",
    "app.apps.power_apps.intelligence_api",
    "app.apps.power_apps.studio_api",
    "app.apps.power_apps.router",
    "app.api.v1.file_storage",
    "app.access.api",
    "app.access.control",
    "app.shared.api",
    "app.shared.communication.gateway",
    "app.enterprise.api",
    "app.ai_agents.security_api",
    "app.common.profile_api",
    "app.forms.router",
    "app.apps.scheduling.router",
    "app.api.v1.scheduled_jobs",
    "app.api.v1.auth",
    "app.access.signup",
    "app.platform_owner.api",
    "app.platform_owner.public_api",
    "app.api.v1.approval_os",
    "app.api.v1.logs",
    "app.api.v1.users",
    "app.api.v1.workflow_engine",
    "app.apps.automation.api.router",
    "app.apps.customization.api.router",
    "app.apps.communication.api.router",
    "app.apps.analytics.api.router",
    "app.apps.ai_copilot.api.router",
    "app.apps.admin_security.api.router",
    "app.apps.saas.api.router",
    "app.apps.business_os.api.router",
    "app.ai_agents.api",
)

COMMON_MODEL_MODULES = (
    "app.suite_mcp.models",
    "app.shared.import_models",
    "app.shared.accounting_sync.models",
    "app.shared.payment_models",
    "app.shared.master_data_models",
    "app.shared.whatsapp_models",
    "app.branches.models",
    "app.models.email_outbox",
    "app.apps.power_apps.models",
    "app.apps.power_apps.runtime_models",
    "app.apps.power_apps.integrations.models",
    "app.apps.power_apps.approvals.models",
    "app.models.security_boundary",
    "app.access.models",
    "app.business_packs.models",
    "app.business_packs.delivery_source_models",
    "app.business_packs.retail.models",
    "app.business_packs.pharma.models",
    "app.business_packs.pharma.recall_models",
    "app.business_packs.pharma.return_models",
    "app.business_packs.restaurant.models",
    "app.business_packs.accounting_firm.models",
    "app.shared.models",
    "app.models.file_storage",
    "app.models.platform",
    "app.forms.models",
    "app.apps.scheduling.models",
    "app.models.deployment",
    "app.models.user",
    "app.models.company",
    "app.common.models",
    "app.models.audit",
    "app.models.approval_os",
    "app.models.notification",
    "app.models.sso",
    "app.models.workflow_engine",
    "app.apps.automation.models",
    "app.apps.customization.models",
    "app.apps.communication.models",
    "app.apps.analytics.models",
    "app.apps.ai_copilot.models",
    "app.apps.admin_security.models",
    "app.apps.saas.models",
    "app.apps.business_os.models",
    "app.ai_agents.models",
    "app.ai_agents.security",
)

APP_MODULES: dict[str, AppModule] = {
    "hrms": AppModule(
        key="hrms",
        label="HRMS",
        router_modules=(
            "app.apps.interns_hub.router",
            "app.api.v1.ai",
            "app.api.v1.assets",
            "app.api.v1.attendance",
            "app.api.v1.background_verification",
            "app.api.v1.benefits",
            "app.api.v1.company",
            "app.api.v1.custom_fields",
            "app.api.v1.documents",
            "app.api.v1.engagement",
            "app.api.v1.employees",
            "app.api.v1.expenses",
            "app.api.v1.exit",
            "app.api.v1.fnf",
            "app.api.v1.form16",
            "app.api.v1.helpdesk",
            "app.api.v1.holidays",
            "app.api.v1.hrms_compliance_exports",
            "app.api.v1.leave",
            "app.api.v1.leave_payroll",
            "app.api.v1.lms",
            "app.api.v1.notifications",
            "app.api.v1.onboarding",
            "app.api.v1.org_structure",
            "app.api.v1.payroll",
            "app.api.v1.payroll_delivery",
            "app.api.v1.payroll_extensions",
            "app.api.v1.payroll_bank_advice",
            "app.api.v1.performance",
            "app.api.v1.profile_change_requests",
            "app.api.v1.probation",
            "app.api.v1.recruitment",
            "app.api.v1.reports",
            "app.api.v1.enterprise",
            "app.api.v1.sso",
            "app.api.v1.shift_roster",
            "app.api.v1.statutory",
            "app.api.v1.statutory_compliance",
            "app.api.v1.tax_declaration",
            "app.api.v1.timesheets",
            "app.api.v1.whatsapp_ess",
            "app.api.v1.workflow",
        ),
        model_modules=(
            "app.apps.interns_hub.models",
            "app.apps.interns_hub.management_models",
            "app.apps.interns_hub.operations_models",
            "app.models.company",
            "app.models.employee",
            "app.models.expense",
            "app.models.attendance",
            "app.models.leave",
            "app.models.payroll",
            "app.models.timesheet",
            "app.models.recruitment",
            "app.models.onboarding",
            "app.models.performance",
            "app.models.helpdesk",
            "app.models.document",
            "app.models.asset",
            "app.models.exit",
            "app.models.target",
            "app.models.platform",
            "app.models.lms",
            "app.models.engagement",
            "app.models.whatsapp_ess",
            "app.models.statutory_compliance",
            "app.models.benefits",
            "app.models.background_verification",
        ),
        seed_module="app.db.init_db",
    ),
    "crm": AppModule(
        key="crm",
        label="CRM",
        router_modules=("app.apps.crm.api.router",),
        model_modules=("app.apps.crm.models", "app.apps.crm.contact_identity"),
    ),
    "project_management": AppModule(
        key="project_management",
        label="Project Management",
        router_modules=("app.apps.project_management.api.router", "app.ai_operator.api"),
        model_modules=("app.apps.project_management.models", "app.ai_operator.models"),
    ),
    "srm": AppModule(
        key="srm",
        label="Sales & Inventory Management",
        router_modules=(
            "app.business_packs.retail.api",
            "app.business_packs.pharma.api",
            "app.business_packs.pharma.return_api",
            "app.business_packs.restaurant.api",
            "app.business_packs.accounting_firm.api",
            "app.apps.srm.api.router", "app.apps.srm.industry_api", "app.apps.srm.prebooking_workflows", "app.apps.srm.appointment_booking",
            "app.apps.srm.service_checkout_options_api", "app.apps.srm.service_checkout_api", "app.apps.srm.anonymous_cash_api", "app.apps.srm.pos_surface_api",
        ),
        model_modules=("app.apps.srm.models", "app.apps.srm.industry_models", "app.apps.srm.service_checkout_models", "app.apps.srm.anonymous_cash_models", "app.business_packs.pharma.recall_models", "app.business_packs.restaurant.models", "app.business_packs.accounting_firm.models"),
    ),
    "fam": AppModule(
        key="fam",
        label="Finance & Accounting Management",
        router_modules=("app.apps.fam.api.router",),
        model_modules=("app.apps.fam.models",),
    ),
}


def normalize_app_key(value: str) -> str:
    return value.strip().lower().replace("-", "_")


def get_installed_app_keys() -> list[str]:
    keys = [normalize_app_key(item) for item in settings.INSTALLED_APPS]
    return [key for key in keys if key in APP_MODULES]


def is_app_enabled(key: str) -> bool:
    return normalize_app_key(key) in get_installed_app_keys()


def iter_enabled_modules() -> Iterable[AppModule]:
    for key in get_installed_app_keys():
        yield APP_MODULES[key]


def import_model_modules() -> None:
    for module_name in COMMON_MODEL_MODULES:
        import_module(module_name)
    if is_app_enabled("crm") or is_app_enabled("project_management"):
        import_module("app.shared.catalog_models")
        import_module("app.shared.plan_models")
        import_module("app.shared.follow_ups")
    for module in iter_enabled_modules():
        for module_name in module.model_modules:
            import_module(module_name)


def build_api_router() -> APIRouter:
    from app.access.catalog import register_routes
    api_router = APIRouter()
    for module_name in COMMON_ROUTER_MODULES:
        module = import_module(module_name)
        register_routes(module.router, module_name)
        api_router.include_router(module.router)
    if is_app_enabled("crm") or is_app_enabled("project_management"):
        from app.shared.catalog import router as catalog_router
        register_routes(catalog_router, "app.shared.catalog")
        api_router.include_router(catalog_router)
        from app.shared.plan_api import router as plan_router
        register_routes(plan_router, "app.shared.plan_api")
        api_router.include_router(plan_router)
        from app.shared.follow_ups import router as follow_up_router
        register_routes(follow_up_router, "app.shared.follow_ups")
        api_router.include_router(follow_up_router)
        from app.shared.record_360 import router as record_360_router
        register_routes(record_360_router, "app.shared.record_360")
        api_router.include_router(record_360_router)
    for app_module in iter_enabled_modules():
        for module_name in app_module.router_modules:
            module = import_module(module_name)
            register_routes(module.router, module_name, app_module.key)
            api_router.include_router(module.router)
    if is_app_enabled("crm") or is_app_enabled("srm"):
        from app.shared.record_templates import router as record_templates_router
        register_routes(record_templates_router, "app.shared.record_templates")
        api_router.include_router(record_templates_router)
    for app_module in iter_enabled_modules():
        if app_module.shared_services and app_module.service_registration:
            import_module(app_module.service_registration).register_services()
    from app.core.route_policy import enforce_private_defaults
    enforce_private_defaults(api_router)
    return api_router
