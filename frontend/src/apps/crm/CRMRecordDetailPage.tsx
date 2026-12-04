import "./crm-record-detail.css";
import { Dialog, DialogContent, DialogTitle } from "@/components/ui/dialog";
import BusinessProfileFields from "@/shared/master-data/BusinessProfileFields";
import { leadSourceOptions } from "@/lib/form-defaults";
import { crmLocalDateTime } from "./dateTime";
import RecordTemplatePicker from '@/shared/template-design/RecordTemplatePicker';
import { useInitialLoading } from "@/hooks/use-initial-loading";
import FieldControl, { fieldShown } from "@/shared/custom-fields/FieldControl";
import Record360Workspace from "@/shared/records/Record360Workspace";
import { PaymentRequestButton } from "@/shared/payments/PaymentRequests";
import GridTable from "@/shared/data-grid/GridTable";
import { CompanyFinancialDataPanel, FinancialDataPanel } from "./FinancialDataTab";
import { BirthdayEditor, ContactCommunicationPanel } from "@/shared/master-data/CommunicationEditor";
import { lazy, Suspense, useRef } from "react";
import { canAccessRoute } from "@/lib/roles";
import MobileLeadDetails from "./leads/MobileLeadDetails";
import { useMobile } from "@/components/mobile/useMobile";
import type { ActionSpec } from "@/components/actions";
import CompactActions from "@/components/actions/CompactActions";
import { ActionToolbar, IconActionButton } from "@/components/actions";
import RecordSections from "@/components/RecordSections";
import { NativeSelect } from "@/components/ui/native-select";
import CompactForm from "@/components/forms/CompactForm";
import CustomerFollowUps from "@/shared/follow-ups/CustomerFollowUps";
import { recordPreviewProps } from "@/components/RecordQuickPreview";
import CatalogAssociations from "@/shared/catalog/CatalogLinesEditor";
import {dealError} from "./deals/deal-utils";
import {useAuthStore} from "@/store/authStore";
import {crmScope,useCRMProductivity} from "./productivityStore";
import CRMStageDialog from "./CRMStageDialog";
import { useRefreshableEffect } from "@/lib/page-refresh";
import { ConversationLauncher } from "@/shared/communication";
import { insertRichMention } from "@/components/rich-text/content";
import RichTextEditor, { RichTextField, RichTextContent, richTextPlainText } from "@/components/rich-text/LazyRichText";
import { PhoneInput } from "@/lib/validation/PhoneInput";
import { phoneFields } from "@/lib/validation";
import CustomerCommercialHistory from "./CustomerCommercialHistory";
import LeadEmployeeAssignment from "./leads/LeadEmployeeAssignment";
import { useEffect, useMemo, useState, type ChangeEvent, type KeyboardEvent, type ReactNode } from "react";
import { Link, useLocation, useNavigate, useParams } from "react-router-dom";
import {
  Activity,
  ArrowLeft,
  CalendarDays,
  CheckCircle2,
  ChevronRight,
  Clock,
  Download,
  Edit3,
  FileCheck2,
  FileText,
  GitMerge,
  Mail,
  MessageSquare,
  Phone,
  Plus,
  Save,
  Sparkles,
  Trash2,
  UserRound,
} from "lucide-react";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { formatCurrency, formatDate, statusColor } from "@/lib/utils";
import AskAiButton from "@/components/ai-agents/AskAiButton";
import { communicationApi } from "@/apps/communication/api";
import { crmApi, type CRMApiRecord, type CRMApiValue, type CRMApprovalRequest, type CRMEnrichmentPreview } from "./api";

const MobileQuickCreate = lazy(() => import("./SalesActions").then(module => ({default: module.CRMQuickCreate})));

type DetailKind = "leads" | "contacts" | "accounts" | "deals" | "quotations";
type DetailRecord = Record<string, any> & {
  related?: Record<string, unknown>;
  timeline?: TimelineEvent[];
  customFields?: CustomFieldDetail[];
};
type TimelineEvent = { type?: string; title?: string; occurredAt?: string; record?: CRMApiRecord };
type CustomFieldDetail = CRMApiRecord & { value?: unknown; valueRecord?: CRMApiRecord };
type MentionUser = CRMApiRecord & { id: number; displayName?: string; email?: string };
type QuickAction = "note" | "task" | "call" | "email" | "meeting" | "quotation";
type InlineFieldType = "text" | "number" | "date" | "datetime" | "select" | "tags";
type DetailInlineConfig = { type: InlineFieldType; apiField?: string; options?: string[] };

const detailConfig: Record<DetailKind, { entity: string; listPath: string; label: string; singular: string; nameKeys: string[]; statusKeys: string[]; keyFields: string[] }> = {
  leads: {
    entity: "leads",
    listPath: "/crm/leads",
    label: "Leads",
    singular: "Lead",
    nameKeys: ["full_name", "name", "email"],
    statusKeys: ["status", "lead_score_label"],
    keyFields: ["full_name", "company_name", "email", "phone", "source", "status", "territory_id", "lead_score", "lead_score_label", "lead_score_mode", "estimated_value", "next_follow_up_at"],
  },
  contacts: {
    entity: "contacts",
    listPath: "/crm/contacts",
    label: "Contacts",
    singular: "Contact",
    nameKeys: ["full_name", "name", "email"],
    statusKeys: ["status", "lifecycle_stage"],
    keyFields: ["full_name", "email", "phone", "job_title", "department", "lifecycle_stage", "status", "next_follow_up_at"],
  },
  accounts: {
    entity: "companies",
    listPath: "/crm/companies",
    label: "Companies",
    singular: "Company",
    nameKeys: ["name", "email"],
    statusKeys: ["status", "account_type"],
    keyFields: ["name", "industry", "account_type", "status", "territory_id", "email", "phone", "city", "annual_revenue"],
  },
  deals: {
    entity: "deals",
    listPath: "/crm/deals",
    label: "Deals",
    singular: "Deal",
    nameKeys: ["name"],
    statusKeys: ["status", "stage_id"],
    keyFields: ["name", "amount", "currency", "probability", "status", "territory_id", "expected_close_date", "company_id", "contact_id", "pipeline_id", "stage_id"],
  },
  quotations: {
    entity: "quotations",
    listPath: "/crm/quotations",
    label: "Quotes",
    singular: "Quote",
    nameKeys: ["quote_number"],
    statusKeys: ["status"],
    keyFields: ["quote_number", "status", "issue_date", "expiry_date", "subtotal", "discount_amount", "tax_amount", "total_amount", "deal_id", "company_id", "contact_id"],
  },
};

const readOnlyKeys = new Set(["id", "organization_id", "organizationId", "created_at", "createdAt", "created_by_user_id", "createdBy", "updated_at", "updatedAt", "updated_by_user_id", "updatedBy", "deleted_at", "deletedAt", "entity", "related", "timeline", "customFields"]);

const detailInlineEditConfig: Record<DetailKind, Record<string, DetailInlineConfig>> = {
  leads: {
    full_name: { type: "text" },
    company_name: { type: "text" },
    email: { type: "text" },
    phone: { type: "text" },
    source: { type: "select", options: ["Website", "Referral", "Event", "Partner", "Phone Call", "Email Campaign", "Other"] },
    status: { type: "select", options: ["New", "Contacted", "Qualified", "Converted", "Lost"] },
    rating: { type: "select", options: ["Hot", "Warm", "Cold"] },
    lead_score: { type: "number" },
    lead_score_mode: { type: "select", options: ["automatic", "manual"] },
    estimated_value: { type: "number" },
    expected_close_date: { type: "date" },
    next_follow_up_at: { type: "datetime" },
    territory_id: { type: "number", apiField: "territoryId" },
    tags_text: { type: "tags" },
  },
  contacts: {
    full_name: { type: "text" },
    email: { type: "text" },
    phone: { type: "text" },
    job_title: { type: "text" },
    department: { type: "text" },
    lifecycle_stage: { type: "select", options: ["Lead", "Opportunity", "Customer", "Inactive"] },
    status: { type: "select", options: ["Active", "Open", "Inactive"] },
    next_follow_up_at: { type: "datetime" },
    owner_user_id: { type: "number", apiField: "ownerId" },
    territory_id: { type: "number", apiField: "territoryId" },
    tags_text: { type: "tags" },
  },
  accounts: {
    name: { type: "text" },
    industry: { type: "text" },
    account_type: { type: "select", options: ["Prospect", "Customer", "Partner", "Vendor"] },
    status: { type: "select", options: ["Active", "Inactive", "Prospect"] },
    email: { type: "text" },
    phone: { type: "text" },
    city: { type: "text" },
    annual_revenue: { type: "number" },
    owner_user_id: { type: "number", apiField: "ownerId" },
    territory_id: { type: "number", apiField: "territoryId" },
    tags_text: { type: "tags" },
  },
  deals: {
    name: { type: "text" },
    amount: { type: "number" },
    probability: { type: "number" },
    status: { type: "select", options: ["Open", "Won", "Lost"] },
    expected_close_date: { type: "date" },
    stage_id: { type: "number" },
    owner_user_id: { type: "number", apiField: "ownerId" },
    territory_id: { type: "number", apiField: "territoryId" },
    tags_text: { type: "tags" },
  },
  quotations: {}, // Commercial corrections use the shared reasoned revision controls.
};

export default function CRMRecordDetailPage({ kind }: { kind: DetailKind }) {
  const mobile = useMobile();
  const { pathname } = useLocation();
  const [mobileQuickCreate, setMobileQuickCreate] = useState("");
  const [mobileAssignmentOpen, setMobileAssignmentOpen] = useState(false);
  const actingUser=useAuthStore(s=>s.user);const {pin}=useCRMProductivity();const [stageOpen,setStageOpen]=useState(false);
  const { id } = useParams();
  const navigate = useNavigate();
  const config = detailConfig[kind];
  const recordId = Number(id);
  const [record, setRecord] = useState<DetailRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const initialLoading = useInitialLoading(loading);
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [editOpen, setEditOpen] = useState(false);
  const [action, setAction] = useState<QuickAction | null>(null);
  const [enrichmentOpen, setEnrichmentOpen] = useState(false);
  const [messageOpen, setMessageOpen] = useState<"sms" | "whatsapp" | null>(null);
  const [approvalSubmitting, setApprovalSubmitting] = useState(false);
  const [pdfGenerating, setPdfGenerating] = useState(false);
  const [leadConverting, setLeadConverting] = useState(false);

  useEffect(() => {
    if (!mobile || !(editOpen || enrichmentOpen || messageOpen || action || mobileQuickCreate)) return;
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null;
    const closeOnEscape = (event: globalThis.KeyboardEvent) => {
      if (event.key !== "Escape" || event.defaultPrevented) return;
      setEditOpen(false);
      setEnrichmentOpen(false);
      setMessageOpen(null);
      setAction(null);
      setMobileQuickCreate("");
    };
    window.addEventListener("keydown", closeOnEscape);
    return () => {
      window.removeEventListener("keydown", closeOnEscape);
      if (previous?.isConnected) previous.focus({ preventScroll: true });
    };
  }, [mobile, editOpen, enrichmentOpen, messageOpen, action, mobileQuickCreate]);

  const loadRecord = () => {
    setLoading(true);
    setError(null);
    crmApi
      .get<DetailRecord>(config.entity, recordId)
      .then((response) => setRecord(response.data))
      .catch((err) => setError(dealError(err) || "CRM record could not be loaded."))
      .finally(() => setLoading(false));
  };

  useRefreshableEffect(() => {
    loadRecord();
  }, [config.entity, recordId]);

  const title = useMemo(() => titleFor(record, config.nameKeys, config.singular), [record, config]);
  const listPath = kind === "accounts" && pathname.startsWith("/crm/accounts/") ? "/crm/accounts" : config.listPath;
  const statusBadges = config.statusKeys.map((key) => valueText(record?.[key])).filter(Boolean);
  const approval = approvalFor(record);
  const approvalStatus = valueText(approval?.status);
  const finalActionBlocked = approvalStatus === "pending" || approvalStatus === "rejected";
  const duplicateCount = duplicateCountFor(record);
  const leadConverted = Boolean(record?.is_converted || (kind === "leads" && String(record?.status).toLowerCase() === "converted"));
  const contactPhone = record?.phone || record?.mobile || record?.mobile_phone;
  const aiContext = getAiContext(kind);

  const updateRecord = (data: CRMApiRecord) => {
    setSaving(true);
    setError(null);
    return crmApi
      .update<DetailRecord>(config.entity, recordId, data)
      .then((response) => {
        setRecord(response.data);
        setEditOpen(false);
      })
      .catch((err) => setError(dealError(err) || "CRM record could not be saved."))
      .finally(() => setSaving(false));
  };

  const saveInlineField = (key: string, value: string | number | boolean | null, extra: CRMApiRecord = {}) => {
    if (!record) return Promise.resolve();
    const configItem = detailInlineEditConfig[kind]?.[key];
    if (!configItem) return Promise.resolve();
    const previous = record;
    const next = { ...record, [key]: value } as DetailRecord;
    setRecord(next);
    setSaving(true);
    setError(null);
    return crmApi
      .update<DetailRecord>(config.entity, recordId, { ...extra, [configItem.apiField || key]: normalizeDetailInlineValue(configItem, value) })
      .then((response) => setRecord(response.data))
      .catch((err) => {
        setRecord(previous);
        throw new Error(dealError(err) || "CRM record could not be saved.");
      })
      .finally(() => setSaving(false));
  };

  const saveCustomField = (field: CustomFieldDetail, value: CRMApiValue) => {
    if (!record) return Promise.resolve();
    const previous = record;
    const customFields = (record.customFields || []).map((item) => (Number(item.id) === Number(field.id) ? { ...item, value } : item)) as CustomFieldDetail[];
    setRecord({ ...record, customFields } as DetailRecord);
    return crmApi
      .upsertCustomFieldValue({
        customFieldId: Number(field.id),
        entity: String(field.entity || config.entity),
        recordId,
        value,
      })
      .then((response) => {
        setRecord((current) => {
          if (!current) return current;
          return {
            ...current,
            customFields: (current.customFields || []).map((item) =>
              Number(item.id) === Number(field.id) ? { ...item, value: response.data.value as CRMApiValue, valueRecord: response.data } : item,
            ),
          } as DetailRecord;
        });
      })
      .catch((err) => {
        setRecord(previous);
        throw new Error(dealError(err) || "Custom field could not be saved.");
      });
  };

  const deleteRecord = () => {
    crmApi.delete(config.entity, recordId).then(() => navigate(config.listPath)).catch((err) => setError(dealError(err) || "CRM record could not be deleted."));
  };

  const recalculateScore = () => {
    if (kind !== "leads") return;
    setSaving(true);
    setError(null);
    crmApi.recalculateLeadScore<DetailRecord>(recordId)
      .then((response) => setRecord(response.data))
      .catch((err) => setError(dealError(err) || "Lead score could not be recalculated."))
      .finally(() => setSaving(false));
  };

  const convertLead = () => {
    if (kind !== "leads" || leadConverted || leadConverting) return;
    setLeadConverting(true);
    setError(null);
    crmApi
      .convertLead<{ lead: DetailRecord; contact?: CRMApiRecord | null; company?: CRMApiRecord | null; deal?: CRMApiRecord | null }>(recordId, {
        createContact: true,
        createCompany: true,
        createDeal: true,
      })
      .then((response) => {
        setRecord(response.data.lead);
        const dealId = response.data.deal?.id;
        const contactId = response.data.contact?.id;
        if (dealId) navigate(`/crm/deals/${dealId}`);
        else if (contactId) navigate(`/crm/contacts/${contactId}`);
      })
      .catch((err) => setError(dealError(err) || "Lead could not be converted."))
      .finally(() => setLeadConverting(false));
  };

  const submitApproval = () => {
    if (!record || !["deals", "quotations"].includes(kind)) return;
    setApprovalSubmitting(true);
    setError(null);
    crmApi
      .submitApproval({ entityType: kind === "deals" ? "deal" : "quotation", entityId: recordId, triggerType: "manual" })
      .then(loadRecord)
      .catch((err) => setError(dealError(err) || "Approval could not be submitted."))
      .finally(() => setApprovalSubmitting(false));
  };

  const openQuotationPdf = (download = false) => {
    if (kind !== "quotations") return;
    setPdfGenerating(true);
    setError(null);
    crmApi
      .quotationPdf(recordId, download)
      .then((response) => {
        const blob = new Blob([response.data], { type: "application/pdf" });
        const url = window.URL.createObjectURL(blob);
        if (download) {
          const link = document.createElement("a");
          link.href = url;
          link.download = `${valueText(record?.quote_number) || `quotation-${recordId}`}.pdf`;
          document.body.appendChild(link);
          link.click();
          link.remove();
          window.setTimeout(() => window.URL.revokeObjectURL(url), 1000);
        } else {
          window.open(url, "_blank", "noopener,noreferrer");
          window.setTimeout(() => window.URL.revokeObjectURL(url), 30000);
        }
        loadRecord();
      })
      .catch((err) => setError(dealError(err) || "Quotation PDF could not be generated."))
      .finally(() => setPdfGenerating(false));
  };

  const crmGrant = actingUser?.access?.grants.crm;
  const crmRole = String(actingUser?.role || "").toLowerCase();
  const mayCreateDeal = (!!actingUser?.is_superuser || (crmGrant ? crmGrant.enabled && crmGrant.actions.includes("create") : ["admin", "super_admin", "crm_super_admin", "crm_org_admin", "crm_sales_manager", "crm_sales_executive"].includes(crmRole))) && (!crmGrant || crmGrant.permissions.some(permission => ["crm_admin", "crm_manage", "crm_deals_manage"].includes(permission))) && canAccessRoute("/crm/deals", actingUser?.role, actingUser?.is_superuser);

  const recordActions: ActionSpec[] = record ? [
                {id:"whatsapp",kind:"whatsapp",prominent:kind === "leads" || kind === "contacts",onSelect:()=>setMessageOpen("whatsapp"),disabled:!contactPhone || finalActionBlocked,disabledReason:!contactPhone ? "Add a mobile number to send WhatsApp messages" : finalActionBlocked ? "Resolve the approval before sending messages" : undefined},
                {id:"email",kind:"email",prominent:true,onSelect:()=>setAction("email"),disabled:!record.email || finalActionBlocked,disabledReason:!record.email ? "Add an email address to compose an email" : finalActionBlocked ? "Resolve the approval before sending email" : undefined},
                ...(kind === "leads" ? [{id:"convert",kind:"convert" as const,prominent:true,primary:!leadConverted,label:leadConverted ? "Converted to Customer" : "Convert Lead to Customer",onSelect:convertLead,loading:leadConverting,disabled:leadConverted,disabledReason:leadConverted ? "This lead has already been converted to a customer" : undefined}] : []),
                ...(kind !== "quotations" ? [{id:"quotation",kind:"quotation" as const,prominent:kind === "accounts" || kind === "contacts",primary:!mobile && kind === "accounts",onSelect:()=>setAction("quotation")}] : []),
                {id:"edit",kind:"edit",available:kind !== "quotations",primary:mobile && kind !== "leads",onSelect:()=>{setError(null);setEditOpen(true);}},
                {id:"call",kind:"call",onSelect:()=>setAction("call"),tooltip:"Log a call with this contact",disabled:!contactPhone,disabledReason:!contactPhone ? "Add a phone number before calling this contact" : undefined},
                {id:"sms",kind:"sms",onSelect:()=>setMessageOpen("sms"),disabled:!contactPhone || finalActionBlocked,disabledReason:!contactPhone ? "Add a mobile number to send SMS" : finalActionBlocked ? "Resolve the approval before sending messages" : undefined},
                {id:"followup",kind:"followup",onSelect:()=>setAction("task"),tooltip:"Create a task for the next follow-up"},
                {id:"note",kind:"note",onSelect:()=>setAction("note")},
                {id:"task",kind:"task",onSelect:()=>setAction("task")},
                ...(["leads","contacts"].includes(kind) ? [{id:"enrich",kind:"enrich" as const,onSelect:()=>setEnrichmentOpen(true)}] : []),
                ...(kind === "leads" ? [{id:"score",kind:"score" as const,onSelect:recalculateScore,loading:saving}] : []),
                ...(["deals","quotations"].includes(kind) ? [{id:"approval",kind:"approve" as const,label:"Submit for approval",onSelect:submitApproval,loading:approvalSubmitting,disabled:approvalStatus === "pending",disabledReason:approvalStatus === "pending" ? "Approval is already pending" : undefined}] : []),
                ...(kind === "quotations" ? [{id:"pdf",kind:"view" as const,label:"Generate PDF",prominent:true,onSelect:()=>openQuotationPdf(false),loading:pdfGenerating},{id:"download",kind:"download" as const,label:"Download PDF",onSelect:()=>openQuotationPdf(true),loading:pdfGenerating}] : []),
                {id:"delete",kind:"delete",available:kind !== "quotations",danger:true,onSelect:deleteRecord,confirm:{title:`Move this ${config.singular.toLowerCase()} to Trash?`,description:"The record will be removed from active views. You can restore it from Relationship Hub.",label:"Move to Trash"}},
              ] : [];

  const fullDetails = record ? (<RecordSections key={`${kind}-${recordId}`} label="CRM record information" sections={[
            {id:"overview",label:"Overview",content:<><DetailFields kind={kind} record={record} fields={config.keyFields} onSave={saveInlineField} saving={saving}/><AICopilotPanel kind={kind} recordId={recordId}/></>},
            {id:"details",label:"Details",content:<><FullDetails kind={kind} record={record} onSave={saveInlineField}/><CustomFields fields={record.customFields || []} onSave={saveCustomField}/></>},
            ...(kind === "accounts" ? [{id:"financial",label:"Financial data",content:<CompanyFinancialDataPanel key={recordId} companyId={recordId}/>}]: []),
            ...(kind === "contacts" ? [{id:"financial",label:"Financial data",content:<FinancialDataPanel key={recordId} contactId={recordId}/>}]: []),
            ...(kind === "contacts" ? [{id:"communication",label:"Communication & birthday",content:<><ContactCommunicationPanel id={recordId}/><BirthdayEditor id={recordId}/></>}] : []),
            {id:"activity",label:"Activity",content:<>{kind === "accounts" && <CustomerFollowUps customerId={recordId}/>}<CommunicationTimeline recordType={kind === "accounts" ? "account" : kind.replace(/s$/, "")} recordId={recordId}/><Timeline events={record.timeline || []} onAction={setAction}/>{["deals","quotations"].includes(kind) && <ApprovalTimeline approval={approval}/>}</>},
            {id:"related",label:"Related",content:<>{["leads","contacts","accounts","deals"].includes(kind) && <CatalogAssociations source="crm" target={kind === "leads" ? "lead" : kind === "contacts" ? "contact" : kind === "deals" ? "deal" : "customer"} id={recordId} currency={kind === "deals" ? String(record.currency || "INR") : undefined}/>} {["accounts","contacts","deals"].includes(kind) && <CustomerCommercialHistory customerId={Number(record.shared_customer_id || (kind === "accounts" ? recordId : 0) || record.company_id || record.companyId || 0)}/>} {kind === "deals" && <CommercialHandoff related={record.related || {}}/>}<RelatedRecords related={record.related || {}}/></>},
          ]}/>) : null;

  return (
    <div className="crm-record-detail min-w-0 space-y-5">
      {mobile && kind !== "leads" && <nav aria-label="Record navigation">
        <Link to={listPath} className="inline-flex min-h-11 items-center gap-2 text-sm font-medium">
          <ArrowLeft className="h-4 w-4" aria-hidden="true" /> {config.label}
        </Link>
      </nav>}
      {!mobile && <nav aria-label="Record navigation" className="flex flex-wrap items-center gap-2 text-sm text-muted-foreground">
        <Link to="/crm" className="hover:text-foreground">CRM</Link>
        <ChevronRight className="h-4 w-4" />
        <Link to={listPath} className="hover:text-foreground">{config.label}</Link>
        <ChevronRight className="h-4 w-4" />
        <span className="min-w-0 break-words text-foreground" aria-current="page">{title}</span>
      </nav>}

      {error && !editOpen ? <div role="alert" className="rounded-md border border-destructive/30 bg-destructive/10 px-4 py-2 text-sm text-destructive">{error}</div> : null}
      {initialLoading ? <div className="rounded-md border bg-card px-4 py-8 text-center text-sm text-muted-foreground">Loading {config.singular.toLowerCase()} details...</div> : null}

      {!initialLoading && record ? (
        <>
          {mobile && kind === "leads" ? <MobileLeadDetails key={recordId} record={record} title={title} actions={recordActions}
            pinned={!!useCRMProductivity.getState().scopes[crmScope(actingUser?.id,actingUser?.access?.companyId)]?.pins.some(p => p.path === `/crm/leads/${recordId}`)}
            onPin={() => pin(crmScope(actingUser?.id,actingUser?.access?.companyId), {path:`/crm/leads/${recordId}`,label:title})}
            onAssign={() => setMobileAssignmentOpen(true)} onAddActivity={() => setAction("meeting")} onCreateDeal={mayCreateDeal ? () => setMobileQuickCreate("deal") : undefined}
            assignment={<LeadEmployeeAssignment compact open={mobileAssignmentOpen} onOpenChange={setMobileAssignmentOpen} leadId={recordId} ownerId={Number(record.ownerId || record.owner_user_id) || undefined} onAssigned={loadRecord}/>}
            discussion={<ConversationLauncher module="CRM" context={{type:"lead",id:recordId}} label="Discuss"/>}
            templates={<RecordTemplatePicker entity="lead" recordId={recordId}/>}
            ai={<AskAiButton module="CRM" relatedEntityType={aiContext.entityType} relatedEntityId={recordId} defaultAgentCode={aiContext.agentCode} defaultPrompt={aiContext.prompt} buttonLabel="Ask AI"/>}
            insights={<AICopilotPanel kind={kind} recordId={recordId}/>}
            details={<>{["Contact", "Business", "CRM"].map(group => <details className="ml-detail-group" key={group} open={group === "Contact"}><summary>{group} information</summary><FullDetails kind={kind} record={record} onSave={saveInlineField} group={group}/>{group === "CRM" && <CustomFields fields={record.customFields || []} onSave={saveCustomField}/>}</details>)}</>}
            activity={<><Record360Workspace key={recordId} kind="lead" id={recordId} onAction={setAction}/><CommunicationTimeline recordType="lead" recordId={recordId}/><Timeline events={record.timeline || []} onAction={setAction}/></>}
            related={<><CatalogAssociations source="crm" target="lead" id={recordId}/><RelatedRecords related={record.related || {}}/></>}
          /> : <>
          <header className="crm-record-header rounded-xl border bg-card p-4 sm:p-5">
            <div className="crm-record-identity min-w-0">
              <h1 className="crm-record-title text-xl font-semibold sm:text-2xl">{title}</h1>
              <div className="mt-2 flex flex-wrap items-center gap-2">
                  {statusBadges.map((status) => <Badge key={status} className={statusColor(status)}>{status}</Badge>)}
                  {approvalStatus ? <Badge className={statusColor(approvalStatus)}>Approval {labelFor(approvalStatus)}</Badge> : null}
                  {kind === "quotations" ? <Badge className={statusColor(valueText(record.pdfStatus || record.pdf_status) || "not generated")}>PDF {labelFor(valueText(record.pdfStatus || record.pdf_status) || "not generated")}</Badge> : null}
                  {duplicateCount ? <Badge className="bg-amber-100 text-amber-800"><GitMerge className="mr-1 h-3.5 w-3.5" />{duplicateCount} possible duplicate{duplicateCount === 1 ? "" : "s"}</Badge> : null}
              </div>
              <div className="mt-3 flex flex-wrap gap-x-5 gap-y-2 text-sm text-muted-foreground">
                  {kind === "leads" ? <LeadEmployeeAssignment leadId={recordId} ownerId={Number(record.ownerId || record.owner_user_id) || undefined} onAssigned={loadRecord} /> : <span className="flex items-center gap-1"><UserRound className="h-4 w-4" />Owner {valueText(record.ownerId || record.owner_user_id) || "Unassigned"}</span>}
                  <span>Last updated {formatDate(valueText(record.updatedAt || record.updated_at || record.createdAt || record.created_at))}</span>
              </div>
            </div>
            <div className="crm-record-actions">
              <ActionToolbar label={`${config.singular} actions`} actions={recordActions}/>
            </div>
            <div className="crm-record-tools">
              <IconActionButton action="pin" aria-label="Pin record" onClick={()=>pin(crmScope(actingUser?.id,actingUser?.access?.companyId),{path:`/crm/${kind==="accounts"?"companies":kind}/${recordId}`,label:title})}/>
              {kind === "deals" && <Button variant="outline" size="sm" onClick={() => setStageOpen(true)}>Review stage move</Button>}
              {stageOpen && <CRMStageDialog id={recordId} close={() => setStageOpen(false)} saved={loadRecord}/>}
              {["leads","deals","accounts"].includes(kind) && <ConversationLauncher module="CRM" context={{type:kind === "leads" ? "lead" : kind === "deals" ? "deal" : "account", id:recordId}}/>}
              <AskAiButton module="CRM" relatedEntityType={aiContext.entityType} relatedEntityId={recordId} defaultAgentCode={aiContext.agentCode} defaultPrompt={aiContext.prompt}/>
            </div>
          </header>

          {kind === "quotations" && <div className="flex flex-wrap gap-2"><Button asChild variant="outline"><Link to={`/crm/quotes/${recordId}/builder`}>Open quote builder</Link></Button><PaymentRequestButton source="crm_quotation" sourceId={recordId}/></div>}
          {kind === "quotations" ? fullDetails : <Record360Workspace key={`${kind}-${recordId}`} kind={kind === "accounts" ? "company" : kind === "leads" ? "lead" : kind === "contacts" ? "contact" : "deal"} id={recordId} onAction={setAction} details={fullDetails}/>}

          </>}

        </>
      ) : null}

      {mobileQuickCreate && <Suspense fallback={<p role="status">Loading deal form…</p>}><MobileQuickCreate type={mobileQuickCreate} close={() => setMobileQuickCreate("")} saved={() => {setMobileQuickCreate("");loadRecord();}}/></Suspense>}
      {editOpen && record ? <EditRecordModal record={record} title={`Edit ${config.singular}`} saving={saving} error={error} onClose={() => {setEditOpen(false);setError(null);}} onSave={updateRecord} /> : null}
      {enrichmentOpen && record ? <EnrichmentModal kind={kind} record={record} recordId={recordId} onClose={() => setEnrichmentOpen(false)} onDone={(next) => { setRecord(next); setEnrichmentOpen(false); loadRecord(); }} /> : null}
      {messageOpen && record ? <MessageComposeModal kind={kind} record={record} initialChannel={messageOpen} onClose={() => setMessageOpen(null)} onDone={() => { setMessageOpen(null); loadRecord(); }} /> : null}
      {action === "email" && record ? <EmailComposeModal kind={kind} record={record} disabled={finalActionBlocked} approvalStatus={approvalStatus} onClose={() => setAction(null)} onDone={() => { setAction(null); loadRecord(); }} /> : null}
      {action && action !== "email" && record ? <QuickActionModal action={action} kind={kind} record={record} entity={config.entity} recordId={recordId} onClose={() => setAction(null)} onDone={() => { setAction(null); loadRecord(); }} /> : null}
    </div>
  );
}

function DetailFields({ kind, record, fields, onSave, saving }: { kind: DetailKind; record: DetailRecord; fields: string[]; onSave: (key: string, value: string | number | boolean | null, extra?: CRMApiRecord) => Promise<unknown>; saving: boolean }) {
  return (
    <Card>
      <CardHeader><CardTitle>Key Fields</CardTitle></CardHeader>
      <CardContent className="grid gap-3 md:grid-cols-2">
        {fields.map((key) => <InlineField key={key} config={detailInlineEditConfig[kind]?.[key]} fieldKey={key} value={record[key]} countryCode={valueText(record[key+"_country_code"])} onSave={onSave} saving={saving} />)}
      </CardContent>
    </Card>
  );
}

export function CommercialHandoff({ related }: { related: Record<string, unknown> }) {
  const srm = related.srm as CRMApiRecord | undefined;
  if (!srm || typeof srm !== "object") return null;
  const salesOrder = srm.salesOrder as CRMApiRecord | null | undefined;
  const engagement = srm.engagement as CRMApiRecord | null | undefined;
  const contract = srm.contract as CRMApiRecord | null | undefined;
  const billingPlan = srm.billingPlan as CRMApiRecord | null | undefined;
  const pmsProject = srm.pmsProject as CRMApiRecord | null | undefined;
  return (
    <Card>
      <CardHeader><CardTitle>Commercial Handoff</CardTitle></CardHeader>
      <CardContent className="grid gap-3 md:grid-cols-2">
        <HandoffLine label="SRM Sales Order" value={valueText(salesOrder?.order_number || salesOrder?.title)} to={salesOrder?.id ? `/srm/sales-orders` : undefined} />
        <HandoffLine label="SRM Engagement" value={valueText(engagement?.engagement_number || engagement?.name)} to={engagement?.id ? `/srm/engagements` : undefined} />
        <HandoffLine label="SRM Contract" value={valueText(contract?.contract_number || contract?.title)} to={contract?.id ? `/srm/contracts` : undefined} />
        <HandoffLine label="Billing Plan" value={valueText(billingPlan?.name || billingPlan?.billing_type)} to={billingPlan?.id ? `/srm/billing-plans` : undefined} />
        <HandoffLine label="PMS Project" value={valueText(pmsProject?.project_key || pmsProject?.name)} to={pmsProject?.id ? `/pms/projects/${pmsProject.id}` : undefined} />
      </CardContent>
    </Card>
  );
}

function AICopilotPanel({ kind, recordId }: { kind: DetailKind; recordId: number }) {
  const recordType = kind === "accounts" ? "account" : kind === "quotations" ? "quotation" : kind.replace(/s$/, "");
  const summaryHref = `/ai/record-summary?module_name=crm&record_type=${recordType}&record_id=${recordId}`;
  const coachHref = kind === "deals" ? `/ai/deal-coach?module_name=crm&record_type=deal&record_id=${recordId}` : `/ai/copilot?module_name=crm&record_type=${recordType}&record_id=${recordId}`;
  return (
    <Card>
      <CardHeader>
        <CardTitle className="flex items-center gap-2 text-base"><Sparkles className="h-4 w-4" />AI Copilot Panel</CardTitle>
      </CardHeader>
      <CardContent className="space-y-2">
        <p className="text-sm text-muted-foreground">Uses sanitized CRM context and backend AI permissions for this record.</p>
        <div className="flex flex-wrap gap-2">
          <Button asChild variant="outline" size="sm"><Link to={summaryHref}>Record Summary</Link></Button>
          <Button asChild variant="outline" size="sm"><Link to={coachHref}>{kind === "deals" ? "Deal Coach" : "Open Copilot"}</Link></Button>
        </div>
      </CardContent>
    </Card>
  );
}

function HandoffLine({ label, value, to }: { label: string; value: string; to?: string }) {
  return (
    <div className="rounded-md border bg-muted/20 p-3">
      <p className="text-xs font-medium uppercase text-muted-foreground">{label}</p>
      {to && value ? <Link to={to} className="mt-1 block truncate font-medium text-primary hover:underline">{value}</Link> : <p className="mt-1 font-medium">{value || "Not linked"}</p>}
    </div>
  );
}

function InlineField({ fieldKey, value, countryCode, config, onSave, saving }: { fieldKey: string; value: unknown; countryCode?: string; config?: DetailInlineConfig; onSave: (key: string, value: string | number | boolean | null, extra?: CRMApiRecord) => Promise<unknown>; saving: boolean }) {
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState(valueText(value));
  const [code,setCode]=useState(countryCode || (value ? "" : "+91"));
  useEffect(()=>setCode(countryCode || (value ? "" : "+91")),[countryCode,value]);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => setDraft(valueText(value)), [value]);
  const commit = () => {
    if (!config || (draft === valueText(value) && (!phoneFields.has(fieldKey) || code===countryCode))) {
      setEditing(false);
      return;
    }
    setError(null);
    onSave(fieldKey, draft, phoneFields.has(fieldKey) ? {[fieldKey+"_country_code"]:code} : {})
      .then(() => setEditing(false))
      .catch((err) => {
        setError(err?.message || "Could not save. Your draft is retained.");
      });
  };
  return (
    <div className="group rounded-md border bg-muted/25 p-3">
      <p className="text-xs font-medium uppercase tracking-wide text-muted-foreground">{labelFor(fieldKey)}</p>
      {editing ? (
        <div className="mt-2 space-y-1">
          <div className="flex gap-2">
            {["notes","description","body","message","requirements"].includes(fieldKey) ? <RichTextEditor legacyFormat="plain" value={draft} onChange={setDraft} onBlur={commit} label={labelFor(fieldKey)} variant="compact" disabled={saving}/> : phoneFields.has(fieldKey) ? <PhoneInput label={labelFor(fieldKey)} value={draft} countryCode={code} onChange={setDraft} onCountryCodeChange={setCode} /> : <DetailInlineEditor label={labelFor(fieldKey)} config={config && fieldKey === "source" ? { ...config, options: leadSourceOptions() } : config || { type: "text" }} value={draft} onChange={setDraft} onCommit={commit} onCancel={() => { setDraft(valueText(value)); setEditing(false); setError(null); }} />}
            <Button size="sm" aria-label={`Save ${labelFor(fieldKey)}`} onClick={commit} disabled={saving}><Save className="h-4 w-4" /></Button>
          </div>
          {error ? <p className="text-xs text-destructive">{error}</p> : null}
        </div>
      ) : config ? (
        <button type="button" className="mt-1 flex w-full items-center justify-between gap-2 truncate text-left font-medium hover:text-primary" onClick={() => setEditing(true)}>
          <span className="truncate">{renderValue(fieldKey, value)}</span>
          {config ? <Edit3 className="h-3.5 w-3.5 shrink-0 text-muted-foreground opacity-0 group-hover:opacity-100" /> : null}
        </button>
      ) : (
        <div className="mt-1 min-w-0 break-words font-medium">{renderValue(fieldKey, value)}</div>
      )}
    </div>
  );
}

function FullDetails({ kind, record, onSave, group }: { kind: DetailKind; record: DetailRecord; group?: string; onSave: (key: string, value: string | number | boolean | null, extra?: CRMApiRecord) => Promise<unknown> }) {
  const entries = Object.entries(record).filter(([key, value]) => (key !== "phone_validation_issues" || (value !== null && typeof value === "object" && Object.keys(value).length > 0)) && !readOnlyKeys.has(key) && !key.endsWith("Id") && (!group || (/company|industry|website|revenue|business|employees|designation|job_title|source|products|services/i.test(key) ? "Business" : /name|email|phone|mobile|address|city|state|country|postal|zip/i.test(key) ? "Contact" : "CRM") === group));
  return (
    <Card>
      <CardHeader><CardTitle>Full Details</CardTitle></CardHeader>
      <CardContent className="grid gap-2 md:grid-cols-2">
        {entries.map(([key, value]) => (
          <InlineField key={key} config={detailInlineEditConfig[kind]?.[key]} fieldKey={key} value={value} countryCode={valueText(record[key+"_country_code"])} onSave={onSave} saving={false} />
        ))}
      </CardContent>
    </Card>
  );
}

function CustomPhoneField({field,onSave}:{field:CustomFieldDetail;onSave:(field:CustomFieldDetail,value:CRMApiValue)=>Promise<unknown>}){
  const pair=field.value&&typeof field.value==='object'&&!Array.isArray(field.value)?field.value as CRMApiRecord:null;
  const [number,setNumber]=useState(valueText(pair?.national_number ?? field.value));
  const [code,setCode]=useState(valueText(pair?.country_code) || (field.value ? '' : '+91'));
  const [busy,setBusy]=useState(false);const [error,setError]=useState('');
  return <CompactForm className="space-y-2 rounded-md border p-3" onSubmit={event=>{event.preventDefault();if(busy)return;setBusy(true);setError('');void onSave(field,{national_number:number,country_code:code}).catch(()=>setError('Check the phone number and country code.')).finally(()=>setBusy(false));}}>
    <label className="text-sm font-medium">{valueText(field.label || field.field_key)}</label>
    <PhoneInput label={valueText(field.label || field.field_key)} value={number} countryCode={code} onChange={setNumber} onCountryCodeChange={setCode} disabled={busy}/>
    {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
    <Button size="sm" disabled={busy}>Save phone</Button>
  </CompactForm>;
}

function CustomFields({ fields, onSave }: { fields: CustomFieldDetail[]; onSave: (field: CustomFieldDetail, value: CRMApiValue) => Promise<unknown> }) {
  const shown = fields.filter(field => fieldShown(field, "detail"));
  if (!shown.length) return null;
  return <Card><CardHeader><CardTitle>Custom fields</CardTitle></CardHeader><CardContent className="grid gap-4 md:grid-cols-2">{shown.map(field => <CustomFieldEditor key={`${field.id}:${JSON.stringify(field.value)}`} field={field} onSave={onSave}/>)}</CardContent></Card>;
}
function CustomFieldEditor({field,onSave}:{field:CustomFieldDetail;onSave:(field:CustomFieldDetail,value:CRMApiValue)=>Promise<unknown>}) {
  const [value,setValue]=useState<unknown>(field.value);
  const [busy,setBusy]=useState(false),[error,setError]=useState("");
  const dirty=JSON.stringify(value??null)!==JSON.stringify(field.value??null);
  return <div className="space-y-2 rounded-md border p-3"><p className="text-sm font-medium">{String(field.fieldName||field.label||field.field_key)}{Boolean(field.isRequired??field.is_required)&&" *"}</p><FieldControl field={field} value={value} onChange={setValue} disabled={busy||!fieldShown(field,"edit")}/>{error&&<p role="alert" className="text-sm text-destructive">{error}</p>}{dirty&&<div className="flex gap-2"><Button size="sm" type="button" disabled={busy} onClick={async()=>{setBusy(true);setError("");try{await onSave(field,value as CRMApiValue);}catch(e){setError(dealError(e));}finally{setBusy(false);}}}>Save</Button><Button size="sm" type="button" variant="ghost" disabled={busy} onClick={()=>setValue(field.value)}>Cancel</Button></div>}</div>;
}

function ApprovalTimeline({ approval }: { approval?: CRMApprovalRequest | null }) {
  const steps = Array.isArray(approval?.steps) ? approval.steps : [];
  return (
    <Card>
      <CardHeader><CardTitle>Approval Timeline</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        {approval ? (
          <>
            <div className="flex flex-wrap items-center justify-between gap-3 rounded-md border p-3">
              <div>
                <p className="font-medium">{approval.workflow?.name || "Approval request"}</p>
                <p className="text-sm text-muted-foreground">Submitted {formatDate(approval.submittedAt || "")}</p>
              </div>
              <Badge className={statusColor(approval.status)}>{labelFor(approval.status)}</Badge>
            </div>
            {steps.map((step, index) => (
              <div key={String(step.id || index)} className="grid gap-2 rounded-md border bg-muted/20 p-3 md:grid-cols-[1fr_8rem_10rem] md:items-center">
                <p className="text-sm font-medium">Step {index + 1} / Approver {valueText(step.approverId || step.approver_id) || "-"}</p>
                <Badge className={statusColor(valueText(step.status))}>{labelFor(valueText(step.status))}</Badge>
                <p className="text-xs text-muted-foreground">{formatDate(valueText(step.actedAt || step.acted_at))}</p>
              </div>
            ))}
          </>
        ) : (
          <p className="text-sm text-muted-foreground">No approval request has been submitted for this record.</p>
        )}
      </CardContent>
    </Card>
  );
}

function CommunicationTimeline({ recordType, recordId }: { recordType: string; recordId: number }) {
  const [events, setEvents] = useState<CRMApiRecord[]>([]);
  useRefreshableEffect(() => {
    communicationApi.timeline(recordType, recordId).then((data) => setEvents((data.items || []) as CRMApiRecord[])).catch(() => setEvents([]));
  }, [recordType, recordId]);
  return (
    <Card>
      <CardHeader><CardTitle>Communication Timeline</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        {!events.length ? <p className="text-sm text-muted-foreground">No communication events logged yet.</p> : null}
        {events.map((event) => (
          <div key={String(event.id)} className="rounded-md border p-3 text-sm">
            <div className="flex items-center justify-between gap-2"><span className="font-medium">{valueText(event.subject || event.event_type)}</span><Badge variant="outline">{valueText(event.channel)}</Badge></div>
            <p className="mt-1 text-muted-foreground">{valueText(event.summary)}</p>
          </div>
        ))}
      </CardContent>
    </Card>
  );
}

function DetailInlineEditor({ label, config, value, onChange, onCommit, onCancel }: { label: string; config: DetailInlineConfig; value: string; onChange: (value: string) => void; onCommit: () => void; onCancel: () => void }) {
  const common = {
    value,
    "aria-label": label,
    autoFocus: true,
    onChange: (event: ChangeEvent<HTMLInputElement | HTMLSelectElement>) => onChange(event.target.value),
    onKeyDown: (event: KeyboardEvent<HTMLInputElement | HTMLSelectElement>) => {
      if (event.key === "Enter") onCommit();
      if (event.key === "Escape") onCancel();
    },
    onBlur: onCommit,
  };
  if (config.type === "select") {
    const options = config.options || [];
    const choices = value && !options.includes(value) ? [value, ...options] : options;
    return (
      <NativeSelect className="h-10 w-full rounded-md border bg-background px-3 text-sm" {...common}
        onBlur={undefined}
        onKeyDown={event => { if (event.key === "Escape") { event.preventDefault(); event.stopPropagation(); onCancel(); } }}>
        {/* The searchable picker takes focus; choice edits commit through Save. */}
        {choices.map((option) => <option key={option} value={option}>{label === "Source" && option === "Manual" ? "Manual Entry" : option}</option>)}
      </NativeSelect>
    );
  }
  const type = config.type === "number" ? "number" : config.type === "date" ? "date" : config.type === "datetime" ? "datetime-local" : "text";
  return <Input aria-label={label} type={type} value={inputValueForType(config.type, value)} autoFocus onChange={(event) => onChange(event.target.value)} onKeyDown={common.onKeyDown} onBlur={onCommit} />;
}

function normalizeDetailInlineValue(config: DetailInlineConfig, value: string | number | boolean | null) {
  if (value === null || value === "") return null;
  if (config.type === "number") return Number(value);
  if (config.type === "date") return String(value).slice(0, 10);
  if (config.type === "datetime") {
    const date = new Date(String(value));
    return Number.isNaN(date.getTime()) ? value : date.toISOString();
  }
  return value;
}

function inputValueForType(type: InlineFieldType, value: string) {
  if (type === "date") return value ? value.slice(0, 10) : "";
  if (type === "datetime") return value ? value.slice(0, 16) : "";
  return value;
}

function customFieldEditorType(field: CustomFieldDetail): InlineFieldType {
  const fieldType = String(field.fieldType || field.field_type || "text").toLowerCase();
  if (["number", "currency", "decimal", "integer", "user", "owner"].includes(fieldType)) return "number";
  if (fieldType === "date") return "date";
  if (["datetime", "date_time"].includes(fieldType)) return "datetime";
  if (["select", "dropdown", "multi_select"].includes(fieldType)) return "select";
  return "text";
}

function customFieldConfig(field: CustomFieldDetail): DetailInlineConfig {
  const rawOptions = field.options || field.options_json;
  const options = Array.isArray(rawOptions) ? rawOptions.map(String) : undefined;
  return { type: customFieldEditorType(field), options };
}

function Timeline({ events, onAction }: { events: TimelineEvent[]; onAction: (action: QuickAction) => void }) {
  const [filter, setFilter] = useState("all");
  const types = useMemo(() => ["all", ...Array.from(new Set(events.map((event) => timelineType(event)).filter(Boolean)))], [events]);
  const visibleEvents = filter === "all" ? events : events.filter((event) => timelineType(event) === filter);
  return (
    <Card>
      <CardHeader className="space-y-3">
        <div className="flex items-center justify-between gap-3">
          <CardTitle>Activity Timeline</CardTitle>
          <CompactActions className="flex gap-2">
            <Button size="sm" variant="outline" onClick={() => onAction("note")}><Plus className="h-4 w-4" />Note</Button>
            <Button size="sm" variant="outline" onClick={() => onAction("task")}><CheckCircle2 className="h-4 w-4" />Task</Button>
            <Button size="sm" variant="outline" onClick={() => onAction("call")}><Phone className="h-4 w-4" />Call</Button>
            <Button size="sm" variant="outline" onClick={() => onAction("meeting")}><CalendarDays className="h-4 w-4" />Meeting</Button>
          </CompactActions>
        </div>
        <div className="flex gap-2 overflow-x-auto">
          {types.map((type) => (
            <Button key={type} type="button" size="sm" variant={filter === type ? "default" : "outline"} onClick={() => setFilter(type)}>
              {labelFor(type)}
            </Button>
          ))}
        </div>
      </CardHeader>
      <CardContent className="space-y-3">
        {visibleEvents.map((event, index) => <TimelineEventItem key={`${event.type}-${index}`} event={event} />)}
        {!visibleEvents.length ? <p className="text-sm text-muted-foreground">No timeline activity yet.</p> : null}
      </CardContent>
    </Card>
  );
}

function TimelineEventItem({ event }: { event: TimelineEvent }) {
  const [expanded, setExpanded] = useState(false);
  const Icon = iconForTimeline(timelineType(event));
  const description = valueText(event.record?.body || event.record?.description || event.record?.notes || event.record?.outcome);
  const creator = valueText(event.record?.createdBy || event.record?.created_by_user_id || event.record?.authorId || event.record?.ownerId);
  const mentions = Array.isArray(event.record?.mentions) ? event.record?.mentions as CRMApiRecord[] : [];
  const long = description.length > 150;
  return (
    <div className="flex gap-3 rounded-md border bg-muted/20 p-3">
      <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-md bg-primary/10 text-primary"><Icon className="h-4 w-4" /></span>
      <div className="min-w-0 flex-1">
        <div className="flex items-start justify-between gap-3">
          <div className="min-w-0">
            <p className="truncate text-sm font-medium">{event.title || labelFor(timelineType(event))}</p>
            <p className="text-xs text-muted-foreground">{formatDate(event.occurredAt || "")}{creator ? ` / User ${creator}` : ""}</p>
          </div>
          <Badge variant="outline">{labelFor(timelineType(event))}</Badge>
        </div>
        {description ? (
          <div className="mt-2 text-sm text-muted-foreground">
            <RichTextContent legacyFormat="plain" className={expanded || !long ? "" : "line-clamp-3"} value={description}/>
            {long ? <Button variant="link" className="h-auto p-0 text-xs" onClick={() => setExpanded((value) => !value)}>{expanded ? "Collapse" : "Expand"}</Button> : null}
          </div>
        ) : null}
        {mentions.length ? (
          <div className="mt-2 flex flex-wrap gap-2">
            {mentions.map((mention) => {
              const user = mention.user as CRMApiRecord | undefined;
              return <Badge key={String(mention.id)} variant="outline">@{valueText(user?.email || mention.mentionedUserId)}</Badge>;
            })}
          </div>
        ) : null}
      </div>
    </div>
  );
}

function RelatedRecords({ related }: { related: Record<string, unknown> }) {
  const entries = Object.entries(related);
  return (
    <Card>
      <CardHeader><CardTitle>Related Records</CardTitle></CardHeader>
      <CardContent className="space-y-3">
        {entries.map(([key, value]) => (
          <div key={key} className="rounded-md border p-3">
            <div className="mb-2 flex items-center justify-between">
              <p className="text-sm font-semibold">{labelFor(key)}</p>
              <Badge variant="outline">{Array.isArray(value) ? value.length : value ? 1 : 0}</Badge>
            </div>
            {renderRelatedValue(key, value)}
          </div>
        ))}
        {!entries.length ? <p className="text-sm text-muted-foreground">No related records found.</p> : null}
      </CardContent>
    </Card>
  );
}

function CRMDetailDialog({ title, width, description, busy, compactFields, onClose, children }: {
  title: string;
  width: string;
  description?: string;
  busy?: boolean;
  compactFields?: boolean;
  onClose: () => void;
  children: ReactNode;
}) {
  const titleRef = useRef<HTMLHeadingElement>(null);
  return (
    <Dialog open onOpenChange={open => { if (!open && !busy) onClose(); }}>
      <DialogContent
        className={`crm-detail-dialog ${width}`}
        compactFields={compactFields}
        onInteractOutside={event => event.preventDefault()}
        onOpenAutoFocus={event => {
          event.preventDefault();
          titleRef.current?.focus({ preventScroll: true });
        }}
      >
        <div className="crm-detail-dialog-header">
          <DialogTitle ref={titleRef} tabIndex={-1} className="text-lg font-semibold">{title}</DialogTitle>
          {description && <p className="text-sm text-muted-foreground">{description}</p>}
        </div>
        {children}
      </DialogContent>
    </Dialog>
  );
}

function EditRecordModal({ record, title, saving, error, onClose, onSave }: { record: DetailRecord; title: string; saving: boolean; error: string | null; onClose: () => void; onSave: (data: CRMApiRecord) => Promise<void> }) {
  const editableEntries = Object.entries(record).filter(([key, value]) => !readOnlyKeys.has(key) && !key.endsWith("_country_code") && typeof value !== "object" && !["services_offered", "business_types"].includes(key));
  const [draft, setDraft] = useState<CRMApiRecord>(() => ({...Object.fromEntries(editableEntries),...(Object.prototype.hasOwnProperty.call(record,"services_offered")?{services_offered:record.services_offered,business_types:record.business_types}:{}),...Object.fromEntries(Object.entries(record).filter(([key])=>key.endsWith("_country_code")))} as CRMApiRecord));
  const changes = Object.fromEntries(
    Object.entries(draft).filter(([key, value]) => !Object.is(value, record[key])),
  ) as CRMApiRecord;
  return (
    <CRMDetailDialog title={title} width="max-w-3xl" onClose={onClose} busy={saving} compactFields={false}>
      <div className="crm-detail-dialog-body space-y-4">
        <div className="grid gap-3 md:grid-cols-2">
          {Object.prototype.hasOwnProperty.call(record, "services_offered") && <BusinessProfileFields services={draft.services_offered} types={draft.business_types} onChange={(key, value) => setDraft(current => ({...current, [key]: value}))} disabled={saving}/>}
          {editableEntries.map(([key]) => (
            <Field key={key} label={labelFor(key)}>
              {phoneFields.has(key) ? <PhoneInput label={labelFor(key)} value={valueText(draft[key])} countryCode={valueText(draft[key+"_country_code"])} onChange={value=>setDraft(current=>({...current,[key]:value}))} onCountryCodeChange={value=>setDraft(current=>({...current,[key+"_country_code"]:value}))} /> : <Input aria-label={labelFor(key)} value={valueText(draft[key])} onChange={(event) => setDraft((current: CRMApiRecord) => ({ ...current, [key]: event.target.value }))} />}
            </Field>
          ))}
        </div>
      </div>
      <div className="crm-detail-dialog-footer">
        {error && <p className="w-full text-sm text-destructive" role="alert">{error}</p>}
          <Button variant="outline" disabled={saving} onClick={onClose}>Cancel</Button>
        <Button onClick={() => onSave(changes)} disabled={saving || !Object.keys(changes).length}>{saving ? "Saving..." : "Save changes"}</Button>
      </div>
    </CRMDetailDialog>
  );
}

const enrichmentInputFields = [
  ["jobTitle", "Job title"],
  ["company", "Company"],
  ["companyWebsite", "Company website"],
  ["industry", "Industry"],
  ["companySize", "Company size"],
  ["linkedInUrl", "LinkedIn URL"],
  ["location", "Location"],
  ["phone", "Phone"],
  ["emailVerificationStatus", "Email verification"],
] as const;

function EnrichmentModal({ kind, record, recordId, onClose, onDone }: { kind: DetailKind; record: DetailRecord; recordId: number; onClose: () => void; onDone: (record: DetailRecord) => void }) {
  const entityType = kind === "contacts" ? "contact" : "lead";
  const [provider, setProvider] = useState("manual");
  const [draft, setDraft] = useState<CRMApiRecord>(() => ({
    jobTitle: record.job_title || "",
    company: record.company_name || "",
    companyWebsite: record.company_website || record.website || "",
    industry: record.industry || "",
    linkedInUrl: record.linkedin_url || "",
    location: record.city || "",
    phone: record.phone || "",
    phone_country_code: record.phone_country_code || (record.phone ? "" : "+91"),
  }));
  const [preview, setPreview] = useState<CRMEnrichmentPreview | null>(null);
  const [selected, setSelected] = useState<Record<string, boolean>>({});
  const [history, setHistory] = useState<CRMApiRecord[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  useRefreshableEffect(() => {
    crmApi.enrichmentHistory({ entityType, entityId: recordId }).then((response) => setHistory(response.data.items || [])).catch(() => setHistory([]));
  }, [entityType, recordId]);

  const patch = (key: string, value: CRMApiValue) => setDraft((current) => ({ ...current, [key]: value }));
  const runPreview = () => {
    setLoading(true);
    setError(null);
    crmApi
      .enrichmentPreview({ entityType, entityId: recordId, provider, data: draft })
      .then((response) => {
        setPreview(response.data);
        setSelected(Object.fromEntries((response.data.fields || []).filter((field) => field.supported && field.changed).map((field) => [field.key, true])));
      })
      .catch((err) => setError(dealError(err) || "Enrichment preview could not be loaded."))
      .finally(() => setLoading(false));
  };
  const apply = () => {
    if (!preview) return;
    const appliedFields = Object.entries(selected).filter(([, checked]) => checked).map(([key]) => key);
    setLoading(true);
    setError(null);
    crmApi
      .enrichmentApply({ entityType, entityId: recordId, provider, values: preview.values, appliedFields })
      .then((response) => onDone(response.data.record as DetailRecord))
      .catch((err) => setError(dealError(err) || "Enrichment could not be applied."))
      .finally(() => setLoading(false));
  };

  return (
    <CRMDetailDialog title="Enrich Contact" width="max-w-5xl" onClose={onClose} description="Preview provider data and choose exactly which fields to update.">
      <div className="crm-detail-dialog-body space-y-4">
        {error ? <div className="rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</div> : null}
        <div className="grid gap-3 md:grid-cols-[14rem_1fr]">
          <Field label="Provider">
            <NativeSelect className="h-10 w-full rounded-md border bg-background px-3 text-sm" value={provider} onChange={(event) => setProvider(event.target.value)}>
              <option value="manual">Manual enrichment</option>
              <option value="csv_import">CSV/import enrichment</option>
              <option value="third_party">Future third-party provider</option>
            </NativeSelect>
          </Field>
          <div className="grid gap-3 md:grid-cols-3">
            {enrichmentInputFields.map(([key, label]) => (
              <Field key={key} label={label}>
                {key==="phone" ? <PhoneInput label={label} value={valueText(draft[key])} countryCode={valueText(draft.phone_country_code)} onChange={value=>patch(key,value)} onCountryCodeChange={value=>patch("phone_country_code",value)} /> : <Input value={valueText(draft[key])} onChange={(event) => patch(key, event.target.value)} />}
              </Field>
            ))}
          </div>
        </div>
        <div className="flex justify-between gap-2">
          <div className="text-sm text-muted-foreground">{history.length ? `${history.length} previous enrichment event(s)` : "No enrichment history yet."}</div>
          <Button onClick={runPreview} disabled={loading}><Sparkles className="h-4 w-4" />{loading ? "Checking..." : "Preview enrichment"}</Button>
        </div>
        {preview ? (
          <div className="overflow-x-auto rounded-md border">
            <GridTable gridId="apps/crm/CRMRecordDetailPage:table-1" className="w-full min-w-[760px] text-sm">
              <thead className="bg-muted/50 text-left text-xs uppercase text-muted-foreground">
                <tr><th className="px-3 py-2">Apply</th><th className="px-3 py-2">Field</th><th className="px-3 py-2">Current</th><th className="px-3 py-2">Enriched</th><th className="px-3 py-2">Status</th></tr>
              </thead>
              <tbody>
                {preview.fields.map((field) => (
                  <tr {...recordPreviewProps(field)} key={field.key} className="border-t">
                    <td className="px-3 py-2"><input type="checkbox" disabled={!field.supported || !field.changed} checked={Boolean(selected[field.key])} onChange={(event) => setSelected((current) => ({ ...current, [field.key]: event.target.checked }))} /></td>
                    <td className="px-3 py-2 font-medium">{field.label}</td>
                    <td className="px-3 py-2">{valueText(field.oldValue) || "-"}</td>
                    <td className="px-3 py-2">{valueText(field.newValue) || "-"}</td>
                    <td className="px-3 py-2"><Badge variant={field.supported ? "outline" : "secondary"}>{field.supported ? field.changed ? "Ready" : "No change" : "Preview only"}</Badge></td>
                  </tr>
                ))}
              </tbody>
            </GridTable>
          </div>
        ) : null}
      </div>
      <div className="crm-detail-dialog-footer">
          <Button variant="outline" onClick={onClose}>Cancel</Button>
          <Button onClick={apply} disabled={loading || !preview || !Object.values(selected).some(Boolean)}>Apply selected fields</Button>
      </div>
    </CRMDetailDialog>
  );
}

export function QuickActionModal({ action, kind, record, entity, recordId, onClose, onDone, initialValues }: { initialValues?: CRMApiRecord; action: QuickAction; kind: DetailKind; record: DetailRecord; entity: string; recordId: number; onClose: () => void; onDone: () => void }) {
  const [draft, setDraft] = useState<CRMApiRecord>(() => ({...defaultActionPayload(action, kind, record, entity, recordId),...initialValues}));
  const [mentions, setMentions] = useState<MentionUser[]>([]);
  const [error, setError] = useState<string | null>(null);
  const saveLock=useRef(false);
  const [saving, setSaving] = useState(false);
  const targetEntity = actionEntity(action);
  const dateTimeFields = new Set(["due_date", "reminder_at", "call_time", "start_time", "end_time"]);
  const submit = () => {
    if(saveLock.current)return;saveLock.current=true;
    setSaving(true);
    setError(null);
    crmApi
      .create(targetEntity, { ...draft, mentions: mentions.map((user) => ({ id: user.id })) })
      .then(onDone)
      .catch((err) => setError(dealError(err) || "Action could not be saved."))
      .finally(() => {saveLock.current=false;setSaving(false);});
  };
  return (
    <CRMDetailDialog title={quickActionTitle(action)} width="max-w-xl" onClose={onClose} busy={saving}>
      <div className="crm-detail-dialog-body space-y-4">
        {error ? <div className="rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</div> : null}
        <div className="grid gap-3 md:grid-cols-2">
          {Object.entries(draft).filter(([key]) => !key.endsWith("_id") && !key.endsWith("_country_code")).map(([key, value]) => (
            <Field key={key} label={labelFor(key)}>
              {phoneFields.has(key) ? <PhoneInput label={labelFor(key)} value={valueText(value)} countryCode={valueText(draft[key+"_country_code"])} onChange={next=>setDraft(current=>({...current,[key]:next}))} onCountryCodeChange={code=>setDraft(current=>({...current,[key+"_country_code"]:code}))} /> : action === "note" && key === "body" ? (
                <MentionTextarea
                  value={valueText(value)}
                  onChange={(nextValue) => setDraft((current: CRMApiRecord) => ({ ...current, [key]: nextValue }))}
                  mentions={mentions}
                  onMentionsChange={setMentions}
                />
              ) : (
                dateTimeFields.has(key) ? <Input aria-label={labelFor(key)} type="datetime-local" value={crmLocalDateTime(valueText(value))} onChange={event => setDraft(current => ({ ...current, [key]: event.target.value ? new Date(event.target.value).toISOString() : "" }))} onInput={event => { const next = event.currentTarget.value; setDraft(current => ({ ...current, [key]: next ? new Date(next).toISOString() : "" })); }} /> : <Input aria-label={labelFor(key)} type={["issue_date", "expiry_date"].includes(key) ? "date" : "text"} value={valueText(value)} onChange={(event) => setDraft((current: CRMApiRecord) => ({ ...current, [key]: event.target.value }))} />
              )}
            </Field>
          ))}
        </div>
      </div>
      <div className="crm-detail-dialog-footer">
          <Button variant="outline" disabled={saving} onClick={onClose}>Cancel</Button>
          <Button onClick={submit} disabled={saving}>{saving ? "Saving..." : "Save"}</Button>
      </div>
    </CRMDetailDialog>
  );
}

function MentionTextarea({ value, onChange, mentions, onMentionsChange }: { value: string; onChange: (value: string) => void; mentions: MentionUser[]; onMentionsChange: (users: MentionUser[]) => void }) {
  const [query, setQuery] = useState("");
  const [options, setOptions] = useState<MentionUser[]>([]);
  const [open, setOpen] = useState(false);

  useRefreshableEffect(() => {
    if (!open) return;
    const handle = window.setTimeout(() => {
      crmApi.searchUsers({ q: query, limit: 8 }).then((response) => setOptions((response.data.items || []) as MentionUser[])).catch(() => setOptions([]));
    }, 180);
    return () => window.clearTimeout(handle);
  }, [query, open]);

  const updateValue = (nextValue: string) => {
    onChange(nextValue);
    const match = richTextPlainText(nextValue).match(/(?:^|\s)@([A-Za-z0-9._ -]{0,60})$/);
    setQuery(match ? match[1].trim() : "");
    setOpen(Boolean(match));
  };

  const selectUser = (user: MentionUser) => {
    const label = valueText(user.displayName || user.email || `User ${user.id}`);
    const token = `@[${label}](user:${user.id})`;
    onChange(insertRichMention(value, label));
    if (!mentions.some((item) => Number(item.id) === Number(user.id))) {
      onMentionsChange([...mentions, user]);
    }
    setOpen(false);
    setOptions([]);
    setQuery("");
  };

  return (
    <div className="relative md:col-span-2">
      <RichTextField aria-label="Body" value={value} onChange={(event) => updateValue(event.target.value)} rows={5} className="w-full rounded-md border bg-background px-3 py-2 text-sm" />
      {open && options.length ? (
        <div className="absolute z-20 mt-1 max-h-56 w-full overflow-y-auto rounded-md border bg-popover p-1 shadow-lg">
          {options.map((user) => (
            <button key={String(user.id)} type="button" className="flex w-full items-center justify-between rounded px-3 py-2 text-left text-sm hover:bg-muted" onClick={() => selectUser(user)}>
              <span className="font-medium">{valueText(user.displayName || user.email)}</span>
              <span className="text-xs text-muted-foreground">{valueText(user.email)}</span>
            </button>
          ))}
        </div>
      ) : null}
      {mentions.length ? (
        <div className="mt-2 flex flex-wrap gap-2">
          {mentions.map((user) => <Badge key={String(user.id)} variant="outline">@{valueText(user.displayName || user.email)}</Badge>)}
        </div>
      ) : <p className="mt-1 text-xs text-muted-foreground">Type @ to mention a teammate.</p>}
    </div>
  );
}

export function EmailComposeModal({ kind, record, disabled = false, approvalStatus = "", onClose, onDone }: { kind: DetailKind; record: DetailRecord; disabled?: boolean; approvalStatus?: string; onClose: () => void; onDone: () => void }) {
  const entityType = kind === "accounts" ? "account" : kind.replace(/s$/, "");
  const recordName = titleFor(record, detailConfig[kind].nameKeys, detailConfig[kind].singular);
  const [templates, setTemplates] = useState<CRMApiRecord[]>([]);
  const [attachments, setAttachments] = useState<string[]>([]);
  const [draft, setDraft] = useState<CRMApiRecord>(() => ({
    entityType,
    entityId: Number(record.id),
    to: valueText(record.email),
    cc: "",
    bcc: "",
    subject: `Following up on ${recordName}`,
    body: `<p>Hello,</p><p>Following up on ${recordName}.</p>`,
    saveAsDraft: false,
  }));
  const [error, setError] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);

  useRefreshableEffect(() => {
    communicationApi.templates().then((response) => setTemplates((response.items || []) as CRMApiRecord[])).catch(() => setTemplates([]));
  }, [entityType]);

  const patch = (key: string, value: CRMApiValue) => setDraft((current: CRMApiRecord) => ({ ...current, [key]: value }));
  const insertToken = (token: string) => patch("body", `${valueText(draft.body)} ${token}`);
  const applyTemplate = (templateId: string) => {
    const template = templates.find((item) => String(item.id) === templateId);
    if (!template) return;
    patch("subject", renderTemplate(valueText(template.subject), record, recordName));
    patch("body", renderTemplate(valueText(template.body_html || template.body_text), record, recordName));
  };
  const submit = (saveAsDraft: boolean) => {
    if (disabled && !saveAsDraft) {
      setError(`Final send is blocked while approval is ${approvalStatus}.`);
      return;
    }
    setSaving(true);
    setError(null);
    const payload = {
      related_record_type: entityType,
      related_record_id: Number(record.id),
      to_email: valueText(draft.to),
      cc: valueText(draft.cc) || undefined,
      bcc: valueText(draft.bcc) || undefined,
      subject: valueText(draft.subject),
      body: valueText(draft.body),
    };
    (saveAsDraft ? communicationApi.draftEmail(payload) : communicationApi.sendEmail(payload))
      .then((response) => {
        const status = String(response.status || "");
        if (status === "failed" || status === "blocked") {
          setError(String(response.error_message || "Email could not be delivered."));
          return;
        }
        onDone();
      })
      .catch((err) => setError(dealError(err) || "Email could not be saved."))
      .finally(() => setSaving(false));
  };

  return (
    <CRMDetailDialog title="Send Email" width="max-w-3xl" onClose={onClose} busy={saving}>
      <div className="crm-detail-dialog-body space-y-4">
        {error ? <div className="rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</div> : null}
        {disabled ? <div className="rounded-md border border-amber-200 bg-amber-50 px-3 py-2 text-sm text-amber-800">Final send is disabled while approval is {approvalStatus}.</div> : null}
        <div className="grid gap-3 md:grid-cols-2">
          <Field label="Template">
            <NativeSelect className="h-10 rounded-md border bg-background px-3 text-sm" onChange={(event) => applyTemplate(event.target.value)} defaultValue="">
              <option value="">Select template</option>
              {templates.map((template) => <option key={String(template.id)} value={String(template.id)}>{valueText(template.name)}</option>)}
            </NativeSelect>
          </Field>
          <Field label="Insert CRM Field">
            <div className="flex flex-wrap gap-2">
              {["{{contact.name}}", "{{lead.name}}", "{{account.name}}", "{{deal.name}}", "{{record.name}}"].map((token) => (
                <Button key={token} type="button" size="sm" variant="outline" onClick={() => insertToken(token)}>{token}</Button>
              ))}
            </div>
          </Field>
        </div>
        <div className="grid gap-3 md:grid-cols-2">
          <Field label="To"><Input value={valueText(draft.to)} onChange={(event) => patch("to", event.target.value)} /></Field>
          <Field label="CC"><Input value={valueText(draft.cc)} onChange={(event) => patch("cc", event.target.value)} /></Field>
          <Field label="BCC"><Input value={valueText(draft.bcc)} onChange={(event) => patch("bcc", event.target.value)} /></Field>
          <Field label="Subject"><Input value={valueText(draft.subject)} onChange={(event) => patch("subject", event.target.value)} /></Field>
        </div>
        <Field label="Rich text body">
          <RichTextField
            value={valueText(draft.body)}
            onChange={(event) => patch("body", event.target.value)}
            rows={10}
            className="w-full rounded-md border bg-background px-3 py-2 text-sm"
          />
        </Field>
        {kind !== "deals" && <Field label="Attachments">
          <Input type="file" multiple onChange={(event) => setAttachments(Array.from(event.target.files || []).map((file) => file.name))} />
          {attachments.length ? <p className="text-xs text-muted-foreground">{attachments.join(", ")} will be logged with the draft UI. File upload is not connected for CRM email yet.</p> : null}
        </Field>}
      </div>
      <div className="crm-detail-dialog-footer">
          <Button variant="outline" onClick={onClose}>Cancel</Button>
          <Button variant="outline" onClick={() => submit(true)} disabled={saving}>Save as draft</Button>
          <Button onClick={() => submit(false)} disabled={saving || disabled}>{saving ? "Sending..." : "Send"}</Button>
      </div>
    </CRMDetailDialog>
  );
}

export function MessageComposeModal({ kind, record, onClose, onDone, initialChannel = "sms" }: { kind: DetailKind; record: DetailRecord; onClose: () => void; onDone: () => void; initialChannel?: "sms" | "whatsapp" }) {
  const entityType = kind === "accounts" ? "account" : kind.replace(/s$/, "");
  const recordName = titleFor(record, detailConfig[kind].nameKeys, detailConfig[kind].singular);
  const [templates, setTemplates] = useState<CRMApiRecord[]>([]);
  const [history, setHistory] = useState<CRMApiRecord[]>([]);
  const [draft, setDraft] = useState<CRMApiRecord>(() => ({
    entityType,
    entityId: Number(record.id),
    channel: initialChannel,
    to: valueText(record.phone || record.mobile || record.mobile_phone),
    country_code:valueText(record.phone_country_code || record.mobile_country_code),
    templateId: "",
    body: `Hi ${recordName}, following up from our CRM conversation.`,
  }));
  const [error, setError] = useState<string | null>(null);
  const [statusMessage, setStatusMessage] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const channel = valueText(draft.channel) || "sms";
  const body = valueText(draft.body);

  useRefreshableEffect(() => {
    crmApi.messageTemplates({ entityType, channel }).then((response) => setTemplates(response.data.items || [])).catch(() => setTemplates([]));
    crmApi.messages({ entityType, entityId: Number(record.id) }).then((response) => setHistory(response.data.items || [])).catch(() => setHistory([]));
  }, [entityType, channel, record.id]);

  const patch = (key: string, value: CRMApiValue) => setDraft((current: CRMApiRecord) => ({ ...current, [key]: value }));
  const applyTemplate = (templateId: string) => {
    const template = templates.find((item) => String(item.id) === templateId);
    patch("templateId", templateId);
    if (template) patch("body", renderTemplate(valueText(template.body), record, recordName));
  };
  const submit = () => {
    setSaving(true);
    setError(null);
    setStatusMessage(null);
    const templateId = valueText(draft.templateId);
    crmApi
      .sendMessage({ ...draft, templateId: /^\d+$/.test(templateId) ? Number(templateId) : undefined })
      .then((response) => {
        const status = valueText(response.data.status);
        if (status === "failed") {
          setError(valueText(response.data.failureReason || response.data.failure_reason) || "Message failed to send.");
          return;
        }
        setStatusMessage(`${labelFor(channel)} message ${status || "sent"}.`);
        onDone();
      })
      .catch((err) => setError(dealError(err) || "Message could not be sent."))
      .finally(() => setSaving(false));
  };

  return (
    <CRMDetailDialog title="Send SMS/WhatsApp" width="max-w-2xl" onClose={onClose} busy={saving}>
      <div className="crm-detail-dialog-body space-y-4">
        {error ? <div className="rounded-md border border-destructive/30 bg-destructive/10 px-3 py-2 text-sm text-destructive">{error}</div> : null}
        {statusMessage ? <div className="rounded-md border border-emerald-200 bg-emerald-50 px-3 py-2 text-sm text-emerald-800">{statusMessage}</div> : null}
        <div className="grid gap-3 md:grid-cols-2">
          <Field label="Channel">
            <NativeSelect className="h-10 rounded-md border bg-background px-3 text-sm" value={channel} onChange={(event) => { patch("channel", event.target.value); patch("templateId", ""); }}>
              <option value="sms">SMS</option>
              <option value="whatsapp">WhatsApp</option>
            </NativeSelect>
          </Field>
          <Field label="To">
            <PhoneInput label="Recipient phone" value={valueText(draft.to)} countryCode={valueText(draft.country_code)} onChange={value=>patch("to",value)} onCountryCodeChange={value=>patch("country_code",value)} required />
          </Field>
        </div>
        <Field label="Template">
          <NativeSelect className="h-10 w-full rounded-md border bg-background px-3 text-sm" value={valueText(draft.templateId)} onChange={(event) => applyTemplate(event.target.value)}>
            <option value="">Select template</option>
            {templates.map((template) => <option key={String(template.id)} value={String(template.id)}>{valueText(template.name)}</option>)}
          </NativeSelect>
        </Field>
        <Field label="Message">
          <textarea value={body} onChange={(event) => patch("body", event.target.value)} rows={7} className="w-full rounded-md border bg-background px-3 py-2 text-sm" />
          <div className="mt-1 flex justify-between text-xs text-muted-foreground">
            <span>{channel === "sms" ? `${body.length} characters / ${Math.max(1, Math.ceil(body.length / 160))} SMS segment(s)` : `${body.length} characters`}</span>
            <span>{labelFor(channel)}</span>
          </div>
        </Field>
        {history.length ? (
          <div className="rounded-md border bg-muted/25 p-3">
            <p className="text-sm font-medium">Recent messages</p>
            <div className="mt-2 space-y-2">
              {history.slice(0, 3).map((item) => (
                <div key={String(item.id)} className="flex items-start justify-between gap-3 text-sm">
                  <div className="line-clamp-1"><RichTextContent legacyFormat="plain" value={valueText(item.body)}/></div>
                  <Badge variant="outline">{valueText(item.status)}</Badge>
                </div>
              ))}
            </div>
          </div>
        ) : null}
      </div>
      <div className="crm-detail-dialog-footer">
          <Button variant="outline" onClick={onClose}>Cancel</Button>
          <Button onClick={submit} disabled={saving}>{saving ? "Sending..." : "Send"}</Button>
      </div>
    </CRMDetailDialog>
  );
}

function Field({ label, children }: { label: string; children: ReactNode }) {
  return <div className="space-y-2"><Label>{label}</Label>{children}</div>;
}

function defaultActionPayload(action: QuickAction, kind: DetailKind, record: DetailRecord, entity: string, recordId: number): CRMApiRecord {
  const linkField = entity === "companies" ? "company_id" : `${entity.replace(/s$/, "")}_id`;
  const linked = { [linkField]: recordId };
  if (action === "note") return { body: `Note for ${titleFor(record, detailConfig[kind].nameKeys, detailConfig[kind].singular)}`, ...linked };
  if (action === "task") return { title: "Follow up", status: "To Do", priority: "Medium", due_date: new Date().toISOString(), reminder_at: "", ...linked };
  if (action === "call") return { direction: "Outbound", phone_number: valueText(record.phone), phone_number_country_code:valueText(record.phone_country_code) || (record.phone ? "" : "+91"), call_time: new Date().toISOString(), outcome: "Logged", ...linked };
  if (action === "email") return { subject: "Follow up", to_email: valueText(record.email), direction: "Outbound", body: "", ...linked };
  if (action === "meeting") return { title: "Customer meeting", start_time: new Date().toISOString(), end_time: new Date(Date.now() + 30 * 60000).toISOString(), status: "Scheduled", location: "", ...linked };
  const today = new Date();
  const expiry = new Date(today.getTime() + 14 * 86400000);
  if (action === "quotation" && kind === "leads") {
    return {
      quote_number: `QT-${Date.now()}`,
      issue_date: today.toISOString().slice(0, 10),
      expiry_date: expiry.toISOString().slice(0, 10),
      status: "Draft",
      total_amount: Number(record.estimated_value || 0),
    };
  }
  return {
    quote_number: `QT-${Date.now()}`,
    issue_date: today.toISOString().slice(0, 10),
    expiry_date: expiry.toISOString().slice(0, 10),
    status: "Draft",
    total_amount: Number(record.amount || record.total_amount || 0),
    currency: valueText(record.currency) || "INR",
    ...(kind === "deals" ? { deal_id: recordId, company_id: record.company_id, contact_id: record.contact_id } : linked),
  };
}

function actionEntity(action: QuickAction) {
  if (action === "note") return "notes";
  if (action === "task") return "tasks";
  if (action === "call") return "calls";
  if (action === "email") return "emails";
  if (action === "meeting") return "meetings";
  return "quotations";
}

function quickActionTitle(action: QuickAction) {
  return ({ note: "Add Note", task: "Add Task", call: "Add Call", email: "Send Email", meeting: "Log Meeting", quotation: "Create Quotation" } as Record<QuickAction, string>)[action];
}

function renderRelatedValue(key: string, value: unknown) {
  if (Array.isArray(value)) {
    return value.length ? (
      <div className="space-y-2">
        {value.slice(0, 5).map((item, index) => <RelatedLine key={index} item={item as CRMApiRecord} />)}
      </div>
    ) : <p className="text-sm text-muted-foreground">None</p>;
  }
  if (value && typeof value === "object") return <RelatedLine item={value as CRMApiRecord} />;
  return <p className="text-sm text-muted-foreground">{key === "approval" ? "No approval status" : "None"}</p>;
}

function RelatedLine({ item }: { item: CRMApiRecord }) {
  const label = titleFor(item, ["name", "full_name", "quote_number", "subject", "title", "body"], "Record");
  const status = valueText(item.status || item.lifecycle_stage || item.account_type);
  return (
    <div className="min-w-0 rounded-md bg-muted/35 px-3 py-2 text-sm">
      <p className="truncate font-medium">{label}</p>
      {status ? <p className="text-xs text-muted-foreground">{status}</p> : null}
    </div>
  );
}

function titleFor(record: CRMApiRecord | null | undefined, keys: string[], fallback: string) {
  if (!record) return fallback;
  for (const key of keys) {
    const value = valueText(record[key]);
    if (value) return value;
  }
  return fallback;
}

function approvalFor(record: DetailRecord | null | undefined): CRMApprovalRequest | null {
  const approval = record?.related?.approval;
  if (approval && typeof approval === "object" && valueText((approval as CRMApiRecord).status) !== "not_submitted") return approval as CRMApprovalRequest;
  const approvals = record?.related?.approvals;
  if (Array.isArray(approvals) && approvals.length) return approvals[0] as CRMApprovalRequest;
  return null;
}

function duplicateCountFor(record: DetailRecord | null | undefined) {
  const duplicates = record?.related?.duplicates;
  if (!duplicates || typeof duplicates !== "object") return 0;
  return Number((duplicates as CRMApiRecord).count || 0);
}

function getAiContext(kind: DetailKind) {
  if (kind === "leads") {
    return {
      entityType: "lead",
      agentCode: "crm_lead_qualification",
      prompt: "Analyze this lead and suggest next action.",
    };
  }
  if (kind === "deals") {
    return {
      entityType: "deal",
      agentCode: "crm_deal_analyzer",
      prompt: "Analyze this deal health, risk, and next best action.",
    };
  }
  if (kind === "accounts" || kind === "contacts") {
    return {
      entityType: kind === "accounts" ? "customer" : "contact",
      agentCode: "crm_customer_summary",
      prompt: "Summarize this customer and show key risks/opportunities.",
    };
  }
  return {
    entityType: "quotation",
    agentCode: "crm_deal_analyzer",
    prompt: "Analyze this quotation context and suggest next action.",
  };
}

function renderTemplate(template: string, record: CRMApiRecord, recordName: string) {
  const values: Record<string, string> = {
    "{{record.name}}": recordName,
    "{{lead.name}}": recordName,
    "{{contact.name}}": recordName,
    "{{account.name}}": valueText(record.name || record.company_name) || recordName,
    "{{deal.name}}": valueText(record.name) || recordName,
  };
  return Object.entries(values).reduce((text, [token, value]) => text.split(token).join(value), template);
}

function timelineType(event: TimelineEvent) {
  const recordType = valueText(event.record?.activityType || event.record?.activity_type);
  if (recordType) return recordType;
  const type = valueText(event.type);
  if (type === "notes") return "note";
  if (type === "calls") return "call";
  if (type === "emails") return "email";
  if (type === "tasks") return "task";
  if (type === "meetings") return "meeting";
  if (type === "activities") return "activity";
  return type || "system";
}

function iconForTimeline(type: string) {
  if (type.includes("note")) return FileText;
  if (type.includes("call")) return Phone;
  if (type.includes("message") || type.includes("sms") || type.includes("whatsapp")) return MessageSquare;
  if (type.includes("email")) return Mail;
  if (type.includes("task")) return CheckCircle2;
  if (type.includes("meeting")) return CalendarDays;
  if (type.includes("stage") || type.includes("status") || type.includes("field") || type.includes("owner")) return Clock;
  if (type.includes("quotation") || type.includes("approval")) return FileText;
  return Activity;
}

function labelFor(key: string) {
  return key.replace(/_/g, " ").replace(/([A-Z])/g, " $1").replace(/\b\w/g, (char) => char.toUpperCase());
}

function valueText(value: unknown) {
  if (value === null || value === undefined) return "";
  if (typeof value === "object") return "";
  return String(value);
}

function detailValueText(value: unknown): string {
  if (value === null || value === undefined || value === "") return "-";
  if (typeof value === "boolean") return value ? "Yes" : "No";
  if (Array.isArray(value)) return value.map(detailValueText).join(", ") || "-";
  if (typeof value === "object") return Object.entries(value).map(([key, item]) => `${labelFor(key)}: ${detailValueText(item)}`).join("; ") || "-";
  return String(value);
}

function renderValue(key: string, value: unknown) {
  if (["notes","description","body","message","requirements"].includes(key)) return <RichTextContent legacyFormat="plain" value={String(value || "")}/>;
  if (value === null || value === undefined || value === "") return "-";
  if (["services_offered", "business_types"].includes(key) && Array.isArray(value)) return value.join(", ") || "-";
  if (typeof value === "object" || typeof value === "boolean") return detailValueText(value);
  if (key === "lead_score") return `${Number(value)} / ${leadScoreLabel(Number(value))}`;
  if (key.toLowerCase().includes("amount") || key.toLowerCase().includes("revenue") || key === "total") return formatCurrency(Number(value));
  if (key.toLowerCase().includes("date") || key.toLowerCase().includes("_at")) return formatDate(String(value));
  return String(value);
}

function leadScoreLabel(score: number) {
  if (score <= 30) return "Cold";
  if (score <= 70) return "Warm";
  return "Hot";
}
