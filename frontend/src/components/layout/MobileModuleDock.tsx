import { selectedConstruction } from '@/lib/selected-construction';
import { useEffect, useLayoutEffect, useRef, useState } from "react";

import { Link, useLocation, useNavigate } from "react-router-dom";

import { Plus, ArrowUpRight, BarChart3, BriefcaseBusiness, CalendarCheck, CheckCheck, ClipboardList, FileText, FolderKanban, Handshake, ListTodo, Receipt, Users, UserRoundPlus, Wallet, ShoppingCart, Landmark, Workflow, Layers3, ShieldCheck, Sparkles, type LucideIcon } from "lucide-react";
import { moduleContextPath } from "@/lib/common-routes";
import {mobileDockActionAllowed,mobileDockHref,mobileDockCreatesRecord} from "@/lib/mobile-dock-actions";

import { MobileSheet } from "@/components/mobile/MobilePrimitives";

import MobileExperience from "@/components/mobile/MobileExperience";

import MobileTools from "@/components/mobile/MobileTools";

import { useMobile } from "@/components/mobile/useMobile";

import { useQuery } from "@tanstack/react-query";

import { api } from "@/services/api";
import { useRecordScope } from "@/lib/record-scope";

import { canAccessRoute, getRoleNav } from "@/lib/roles";

import { useAuthStore } from "@/store/authStore";

import "./mobile-module-dock.css";
import ModuleNewMenu from "@/components/app/ModuleNewMenu";
import NewMenu from "@/components/app/NewMenu";



type Shortcut = [string, string];

type Item = { label: string; icon: LucideIcon; to: string; actions: Shortcut[]; onSelect?:()=>void; active?:boolean };

const item = (label: string, icon: LucideIcon, to: string, actions: Shortcut[]): Item => ({ label, icon, to, actions });

export const mobileModuleMenus: Record<string, Item[]> = {
  "ai-agents": [
    item("Assistant", Sparkles, "/ai-agents/operator", [["Agent overview", "/ai-agents"], ["Agent configuration", "/ai-agents/config"]]),
    item("Approvals", ShieldCheck, "/ai-agents/approvals", [["Review approvals", "/ai-agents/approvals"], ["Handoff notes", "/ai-agents/handoff"]]),
    item("Activity", BarChart3, "/ai-agents/analytics", [["Usage", "/ai-agents/usage"], ["Logs", "/ai-agents/logs"]]),
  ],
  ai: [
    item("Copilot", Sparkles, "/ai/copilot", [["Summarize record", "/ai/record-summary"], ["Draft workflow", "/ai/workflow-builder"]]),
    item("Insights", BarChart3, "/ai/forecast", [["Deal coach", "/ai/deal-coach"], ["Collection risk", "/ai/collection-risk"], ["Explain report", "/ai/report-explainer"]]),
    item("Activity", ClipboardList, "/ai/action-log", [["Action log", "/ai/action-log"], ["Prompt templates", "/ai/prompt-templates"]]),
  ],
  fam: [
    item("Accounts", Landmark, "/fam/ledgers", [["Ledgers", "/fam/ledgers"], ["Chart of accounts", "/fam/chart-of-accounts"], ["Opening balances", "/fam/opening-balances"]]),
    item("Vouchers", Receipt, "/fam/vouchers", [["Create voucher", "/fam/vouchers/new"], ["Day book", "/fam/day-book"], ["Receivables", "/fam/ar"], ["Payables", "/fam/ap"]]),
    item("Purchases", ShoppingCart, "/fam/purchase-bills", [["Create vendor bill", "/fam/purchase-bills/new"], ["Create expense", "/fam/expenses/new"], ["Recurring schedules", "/fam/recurring-purchases"], ["Vendors", "/fam/parties"]]),
    item("Banking", Wallet, "/fam/banking", [["Bank accounts", "/fam/bank-accounts"], ["Statements", "/fam/bank-statements"], ["Reconciliation", "/fam/bank-reconciliation"], ["Financial reports", "/fam/financial-statements"]]),
  ],
  "power-apps": [
    item("Apps", Layers3, "/power-apps/app-builder", [["App builder", "/power-apps/app-builder"], ["All tools", "/power-apps"]]),
    item("Automations", Workflow, "/power-apps/automations", [["Create automation", "/power-apps/automations/new"], ["Executions", "/power-apps/automations/executions"]]),
    item("Approvals", ShieldCheck, "/power-apps/approvals", [["Approval inbox", "/power-apps/approvals/inbox"], ["Approval designer", "/power-apps/approvals/designer"]]),
  ],

  crm: [

    item("Leads", UserRoundPlus, "/crm/leads", [["Add lead", "/crm/leads?new=leads"], ["Find leads", "/crm/leads"], ["View lead pipeline", "/crm/leads?view=board"], ["Lead performance", "/crm/reports"]]),

    item("Customers", Users, "/crm/companies", [["Contacts", "/crm/contacts"], ["Find customers", "/crm/companies"], ["Customer 360", "/crm/customer-360"], ["Add contact", "/crm/contacts?new=contacts"], ["Add company", "/crm/companies?new=companies"]]),

    item("Deals", Handshake, "/crm/deals", [["Create deal", "/crm/deals?new=deals"], ["View pipeline", "/crm/pipeline"], ["View quotes", "/crm/quotes"], ["Sales forecast", "/crm/forecasting"]]),

    item("Follow-ups", CalendarCheck, "/crm/follow-ups", [["Reminders", "/crm/reminders"], ["Membership Expiry Report", "/crm/membership-expiry"], ["Follow-up worklist", "/crm/follow-ups"], ["Follow-up calendar", "/crm/follow-ups/calendar"], ["Customer follow-ups", "/crm/customer-follow-ups"], ["Activity history", "/crm/activities"], ["Meetings", "/crm/meetings"], ["Calls", "/crm/calls"]]),

  ],

  pms: [

    item("My Work", CheckCheck, "/pms/my-work", [["Today's work", "/pms/my-work"], ["My assignments", "/pms/my-assignments"], ["Work reviews", "/pms/reviews"], ["My notices", "/pms/my-notices"]]),

    item("Projects", FolderKanban, "/pms/projects", [["Create project", "/pms/projects/new"], ["Browse projects", "/pms/projects"], ["Workspace boards", "/pms/workspaces"], ["Project timeline", "/pms/gantt"]]),

    item("Tasks", ListTodo, "/pms/tasks", [["Create task", "/pms/tasks/new"], ["All tasks", "/pms/tasks"], ["Tasks & follow-ups", "/pms/tasks-follow-ups"], ["Backlog & sprints", "/pms/backlog"], ["Task calendar", "/pms/calendar"]]),

    item("Reports", BarChart3, "/pms/reports", [["Project progress", "/pms/analytics/projects"], ["Team workload", "/pms/workload"], ["Team performance", "/pms/analytics/team"], ["Reports & exports", "/pms/reports"]]),

  ],

  srm: [
    item("POS", ShoppingCart, "/srm/pos/terminal", [["Start sale", "/srm/pos/terminal"], ["POS sessions", "/srm/pos/sessions"], ["POS returns", "/srm/pos/returns"]]),

    item("Customers", Users, "/srm/customer-360", [["Customer overview", "/srm/customer-360"], ["Customer follow-ups", "/srm/follow-ups"], ["Sales history", "/srm/sales-orders"], ["Outstanding balances", "/srm/collections"]]),

    item("Quotes", FileText, "/srm/quotes", [["View quotes", "/srm/quotes"], ["Stock Management", "/srm/inventory/stock-management"], ["Products & services", "/srm/products-services"], ["Sales contracts", "/srm/contracts"], ["Sales orders", "/srm/sales-orders"]]),

    item("Orders", ClipboardList, "/srm/sales-orders", [["Sales orders", "/srm/sales-orders"], ["Purchase orders", "/srm/inventory/purchase-orders"], ["Delivery notes", "/srm/inventory/delivery-notes"], ["Invoice drafts", "/srm/invoice-drafts"], ["View invoices", "/srm/invoices"]]),

    item("Payments", Wallet, "/srm/collections", [["Manage collections", "/srm/collections"], ["View invoices", "/srm/invoices"], ["Billing plans", "/srm/billing-plans"], ["Sales Report", "/srm/sales-report"], ["Membership Expiry Report", "/srm/membership-expiry"], ["Reminders", "/srm/send-reminders"], ["Revenue reports", "/srm/reports"]]),

  ],

  hrms: [

    item("People", Users, "/hrms/employees", [["Employee directory", "/hrms/employee-directory"], ["Add employee", "/hrms/employees/new"], ["Onboarding", "/hrms/onboarding"], ["My profile", "/hrms/profile"]]),

    item("Attendance", CalendarCheck, "/hrms/attendance", [["My attendance", "/hrms/my-attendance"], ["Team attendance", "/hrms/attendance"], ["My shift roster", "/hrms/my-roster"], ["Timesheets", "/hrms/timesheets"]]),

    item("Leave", BriefcaseBusiness, "/hrms/leave", [["Apply for leave", "/hrms/leave?new=leave"], ["Leave balances & requests", "/hrms/leave"], ["Request inbox", "/hrms/workflow"], ["Approvals", "/hrms/approval-os"]]),

    item("Payroll", Receipt, "/hrms/payroll", [["My payslips", "/hrms/my-payslips"], ["Manage payroll", "/hrms/payroll"], ["Payslip templates", "/hrms/payroll?tab=templates"], ["Salary payouts", "/hrms/payroll?tab=payouts"], ["Form 16", "/hrms/statutory-compliance?tab=form16"], ["Investment declaration", "/hrms/investment-declaration"], ["Final settlements", "/hrms/fnf-settlements"]]),

  ],

};



export default function MobileModuleDock({menuItems}:{menuItems?:Item[]} = {}) {

  const location = useLocation();
  const navigate=useNavigate();

  const user = useAuthStore(state => state.user);
  const construction = selectedConstruction(user);
  const scope = useRecordScope();
  const navigationContext=useRef({scope,key:location.key});
  navigationContext.current={scope,key:location.key};
  const pendingCreation=useRef<{to:string;label:string;scope:string;key:string}|null>(null);
  const mounted=useRef(true);
  useEffect(()=>{mounted.current=true;return()=>{mounted.current=false;pendingCreation.current=null;};},[]);

  const [selected, setSelected] = useState<Item | null>(null);

  const mobile = useMobile();

  useLayoutEffect(() => {setSelected(null);pendingCreation.current=null;}, [location.key]);
  useLayoutEffect(() => { if (!mobile) {setSelected(null);pendingCreation.current=null;} }, [mobile]);

  const contextPath = moduleContextPath(location.pathname, location.search);
  const module = contextPath.split("/")[1];
  // Other installed modules reuse their authorized, code-owned navigation.
  const modulePages = mobile ? getRoleNav(user?.role, user?.is_superuser, contextPath).filter(entry => entry.to.split("?")[0].startsWith(`/${module}/`) || entry.to === `/${module}`) : [];
  const fallback = modulePages.filter((entry,index) => modulePages.findIndex(other=>other.to===entry.to)===index).slice(0,4).map(entry=>item(entry.label,entry.icon as LucideIcon,entry.to,modulePages.filter(other=>other.group===entry.group&&other.to!==entry.to).slice(0,6).map(other=>[other.label,other.to] as Shortcut)));
  if(fallback.length && !mobileModuleMenus[module] && !menuItems){
    for(const extra of [item("Apps",Layers3,"/dashboard",[]),item("Settings",Layers3,"/settings",[]),item("Notifications",ClipboardList,"/notifications",[])]){
      if(fallback.length>=3)break;
      if(!fallback.some(entry=>entry.to===extra.to)&&canAccessRoute(extra.to,user?.role,user?.is_superuser))fallback.push(extra);
    }
  }
  const menus = menuItems || mobileModuleMenus[module] || (fallback.length ? fallback : undefined);

  const allowed = (to: string) => canAccessRoute(to.split("?")[0], user?.role, user?.is_superuser);

  const shortcutAllowed=([label,to]:Shortcut)=>mobileDockActionAllowed(user,label,to);
  const href=(to:string,label='')=>mobileDockHref(to,{pathname:contextPath,search:location.search},label);
  const actions = selected?.actions.filter(shortcutAllowed) || [];
  useEffect(()=>{setSelected(null);pendingCreation.current=null;},[scope]);
  const canReadLeaveApprovals = Boolean(user?.is_superuser || (user?.access?.managed
    ? user.access.grants.hrms?.permissions.includes("leave_approve")
    : /admin|manager|hr|ceo/i.test(user?.role || "")));

  const badges = useQuery<Record<string, number>>({

    queryKey: ["mobile-action-badges", user?.id, user?.access?.companyId, module, canReadLeaveApprovals, scope, construction],

    queryFn: async (): Promise<Record<string, number>> => {

      if ((module === "crm" || module === "srm") && allowed(`/${module}/follow-ups`)) { const r = await api.get("/follow-ups/statistics", { progress: false }); return { "Follow-ups": Number(r.data.Overdue || 0) }; }

      if (module === "pms" && !construction && allowed("/pms/my-work")) { const r = await api.get("/project-management/tasks", { params: { workView: "mine", pageSize: 1 }, progress: false }); return { "My Work": Number(r.data.summary?.overdue || 0), Tasks: Number(r.data.summary?.in_review || 0) }; }

      if (module === "hrms" && canReadLeaveApprovals) { const r = await api.get("/leave/requests", { params: { status: "Pending" }, progress: false, recordCache: false }); const rows = Array.isArray(r.data) ? r.data : r.data.items; return { Leave: Array.isArray(rows) ? rows.length : 0 }; }

      return {};

    }, enabled: mobile && !!menus && !!user && (module!=="srm"||menus.some(entry=>entry.label==="Follow-ups")), staleTime: 30000, refetchInterval: 60000, retry: false,

  });

  const contextParams=new URLSearchParams(location.search);
  const projectContext=contextParams.get('projectId')||contextParams.get('project')||contextPath.match(/^\/pms\/projects\/(\d+)(?:\/|$)/)?.[1]||'';
  const memoryKey = `mobile-tab:${user?.id}:${user?.access?.companyId}:${sessionStorage.getItem("suite-branch") || "default"}:${contextParams.get('workspace')||contextParams.get('workspace_id')||''}:${projectContext}`;

  useEffect(() => { if (!mobile || !menus) return; const entry = menus.find(entry => entry.to === location.pathname); if (entry && !new URLSearchParams(location.search).has("new")) { try { sessionStorage.setItem(`${memoryKey}:${entry.to}`, location.pathname + location.search); } catch { /* Optional browser persistence. */ } } }, [mobile, menus, location.pathname, location.search, memoryKey]);

  if (!mobile) return null;
  if (!menus) return <><MobileExperience/><MobileTools/></>;

  const matches = (to: string) => contextPath === to.split("?")[0] || contextPath.startsWith(to.split("?")[0] + "/");

  const aliases: Record<string, Record<string, string>> = { pms: { workspaces: "Projects", gantt: "Projects", portfolio: "Projects", reviews: "My Work", "my-assignments": "My Work", analytics: "Reports", workload: "Reports" }, crm: { contacts: "Customers", "customer-360": "Customers", accounts: "Customers", pipeline: "Deals", quotes: "Deals", quotations: "Deals", activities: "Follow-ups" }, srm: { pos: "POS", invoices: "Payments", collections: "Payments", "invoice-drafts": "Orders", contracts: "Quotes", "products-services": "Quotes" }, hrms: { "my-attendance": "Attendance", "my-roster": "Attendance", timesheets: "Attendance", "employee-directory": "People", profile: "People", onboarding: "People", "my-payslips": "Payroll", "investment-declaration": "Payroll", "approval-os": "Leave", workflow: "Leave" } };

  const alias = aliases[module]?.[location.pathname.split("/")[2]] || (module === "pms" && /^\/pms\/?$/.test(location.pathname) ? "Projects" : undefined);

  const current = menus.find(entry=>entry.active) || menus.find(entry => entry.label === alias) || menus.find(entry => matches(entry.to)) || menus.find(entry => entry.actions.some(([, to]) => matches(to))) || menus[0];

  const moduleRole = user?.access?.grants[module === "pms" ? "project_management" : module]?.role || user?.role || "";
  const personal = !user?.is_superuser && /employee|intern|self|member/i.test(moduleRole);
  const manager = !personal && /manager|lead|hr/i.test(moduleRole);

  const destination = (entry: Item) => {

    const preferred = personal && module === "hrms" ? ({ People: "/hrms/profile", Attendance: "/hrms/my-attendance", Payroll: "/hrms/my-payslips" } as Record<string, string>)[entry.label] : undefined;

    let remembered: string | null = null; try { remembered = sessionStorage.getItem(`${memoryKey}:${entry.to}`); } catch { /* No saved state. */ }

    const target=preferred&&allowed(preferred)?preferred:allowed(entry.to)?(remembered?.split("?")[0]===entry.to?remembered:entry.to):entry.actions.find(shortcutAllowed)?.[1];
    return target?href(target):undefined;

  };

  const rank = (label: string) => personal ? Number(/^(My |Apply|Today)/.test(label)) : manager ? Number(/Team|Approvals|review|workload|performance/i.test(label)) : Number(/^(Add |Create |Manage )/.test(label));
  const orderedActions = [...actions].sort(([a],[b])=>rank(b)-rank(a));

  return <>

    <MobileExperience /><MobileTools onQuickActions={() => setSelected(current)} quickActionsLabel={`${current.label} shortcuts`} />
    <ModuleNewMenu>{(actions, loading) => <NewMenu key={location.key} actions={actions} disabled={loading} floating />}</ModuleNewMenu>

    <nav className="mobile-module-dock" style={{gridTemplateColumns:`repeat(${menus.length},minmax(0,1fr))`}} aria-label={`${module.toUpperCase()} mobile navigation`}>

      {menus.map(entry => {

        const Icon = entry.icon;

        const active = current === entry;

        const target = destination(entry);

        const count = badges.data?.[entry.label] || 0;

        return <div className={`mobile-dock-item ${active ? "is-active" : ""}`} key={entry.label}>

          {target ? <Link to={target} onClick={entry.onSelect?event=>{event.preventDefault();entry.onSelect?.();}:undefined} aria-label={entry.label} aria-describedby={count > 0 ? `mobile-count-${module}-${entry.label.replace(/\W/g, "")}` : undefined} aria-current={active ? "page" : undefined} className="mobile-dock-destination"><span className="mobile-dock-icon"><Icon size={22} strokeWidth={1.8} aria-hidden="true" />{count > 0 && <span id={`mobile-count-${module}-${entry.label.replace(/\W/g, "")}`} className="mobile-dock-badge" aria-label={`${count} need attention`}>{count > 99 ? "99+" : count}</span>}</span><span>{entry.label}</span></Link> : <span className="mobile-dock-destination" aria-disabled="true"><Icon size={22}/><span>{entry.label}</span></span>}
          <button type="button" className="mobile-dock-submenu" aria-label={`${entry.label} shortcuts`} aria-haspopup="dialog" aria-expanded={selected?.label===entry.label} disabled={!target&&!entry.actions.some(shortcutAllowed)} onClick={()=>setSelected(entry)}><Plus size={18} aria-hidden="true"/></button>

        </div>;

      })}

    </nav>

    <MobileSheet open={!!selected} onClose={() => setSelected(null)} title={selected?.label || "Quick actions"} onClosed={()=>{
      const action=pendingCreation.current;pendingCreation.current=null;
      // Restore the sheet trigger before the next form mounts and traps focus.
      if(action)requestAnimationFrame(()=>{if(mounted.current&&navigationContext.current.scope===action.scope&&navigationContext.current.key===action.key&&mobileDockActionAllowed(useAuthStore.getState().user,action.label,action.to))navigate(action.to);});
    }}>

      <span className="mobile-dock-eyebrow">{module === "srm" ? "SALES" : module.toUpperCase()} · QUICK ACTIONS</span>

      <div className="mobile-dock-actions">{selected&&destination(selected)&&<Link to={destination(selected)!} onClick={event=>{if(selected.onSelect){event.preventDefault();selected.onSelect();}setSelected(null);}}><span>Open {selected.label}</span><ArrowUpRight size={18} aria-hidden="true"/></Link>}{orderedActions.map(([label, to]) => <Link key={label} to={href(to,label)} onClick={event=>{if(mobileDockCreatesRecord(label,to)&&event.button===0&&!event.metaKey&&!event.ctrlKey&&!event.shiftKey&&!event.altKey){event.preventDefault();pendingCreation.current={to:href(to,label),label,scope,key:location.key};}setSelected(null);}}><Plus size={18} aria-hidden="true"/><span>{label}</span><ArrowUpRight size={18} aria-hidden="true" /></Link>)}</div>

    </MobileSheet>

  </>;

}

