import { FallbackChoice, FallbackAttempts } from '@/components/ai-agents/ProviderFallback';
import TaskRoutingBasis from '@/components/ai-agents/TaskRoutingBasis';
import { Button } from "@/components/ui/button";
import { parseRadarRequest, type RadarRequest } from "./radarRequest";
import AIWorkspacePanel from "./AIWorkspacePanel";
import DailyBriefing, { EvidenceLinks, type EvidenceSource } from './DailyBriefing';
import NativeOperations from './NativeOperations';
import FollowThroughPanel from './FollowThroughPanel';
import OperationsPanel from './OperationsPanel';
import RequestHistory from './RequestHistory';
import LocalNlpPanel,{ LocalAnswer } from './LocalNlpPanel';
import CompactActions from "@/components/actions/CompactActions";
import { NativeSelect } from "@/components/ui/native-select";
import { useEffect, useRef, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { CheckCircle2, Clock3, Loader2, Mic, MicOff, Send, ShieldCheck, Sparkles } from 'lucide-react';
import { api } from '@/services/api';
import { useRecordScope } from '@/shared/records/Record360Workspace';

type Tool={name:string;module:string;description:string;approval_required:boolean;record_id_required:boolean};
type Run={can_resume?:boolean;id:number;command:string;status:string;plan_hash:string;plan:{summary:string;question?:string;steps:{tool:string;record_id?:number|object;payload:Record<string,unknown>}[]}|null;receipts:{step:number;tool:string;record_id:number;status:string;pms_run_id?:number;delivery_counts?:Record<string,number>}[];result?:{can_retry_planning?:boolean;planning_issue?:string;citations?:EvidenceSource[];evidence_note?:string;request?:{module?:string;provider?:string;parent_run_id?:number}};error_code?:string;pms_previews?:Record<string,{id:number;kind:string;project_id:number;impact?:unknown;manual?:string[]}>};
const ROOT='/ai-operator/suite';
const modules=['HRMS','CRM','SRM','FAM','PMS'];
function errorText(e:any){const d=e?.response?.data?.detail;if(['ECONNABORTED','ERR_NETWORK'].includes(e?.code))return 'The request may still be running. Retry the unchanged message to recover it without another model call, or inspect Recent requests.';return typeof d==='string'?d:'This request could not finish. Check your permissions, module configuration and connection.';}
function Value({value}:{value:unknown}){
  if(value==null)return <span className="text-muted-foreground">None</span>;
  if(Array.isArray(value))return <ul className="space-y-2">{value.map((v,i)=><li key={i} className="rounded border p-2"><Value value={v}/></li>)}</ul>;
  if(typeof value==='object')return <dl className="space-y-1">{Object.entries(value).filter(([,v])=>v!=null).map(([k,v])=><div key={k}><dt className="text-xs text-muted-foreground">{k.replace(/_/g,' ')}</dt><dd><Value value={v}/></dd></div>)}</dl>;
  return <span>{String(value)}</span>;
}

export default function SuiteOperatorPage(){
  const scope=useRecordScope();
  return <ScopedSuiteOperatorPage key={scope}/>;
}
function ScopedSuiteOperatorPage(){
  const [params,setParams]=useSearchParams();
  const [scopeRevision,setScopeRevision]=useState(0);
  const scopeEpoch=useRef(0);
  useEffect(()=>{const reset=()=>{scopeEpoch.current++;setScopeRevision(x=>x+1);setCurrent(null);setRuns([]);setProviders([]);setFallbackProvider('');setAnalytics(null);setProjects([]);setTasks([]);setMemories([]);setSources([]);setRecordIds({});setWorkspaces([]);setWorkspace('');setProject('');setArtifactReply('');setArtifactRequest({id:0});setText('');setRevision(false);pendingRequest.current=null;};window.addEventListener('suite:organization-changed',reset);window.addEventListener('suite:branch-changed',reset);return()=>{window.removeEventListener('suite:organization-changed',reset);window.removeEventListener('suite:branch-changed',reset);};},[]);
  const [artifactRequest,setArtifactRequest]=useState<RadarRequest>({id:0}),[artifactReply,setArtifactReply]=useState('');
  const [workspace,setWorkspace]=useState(params.get('workspace')||params.get('workspace_id')||''),[workspaces,setWorkspaces]=useState<{id:number;name:string}[]>([]);
  const [tools,setTools]=useState<Tool[]>([]),[sources,setSources]=useState<string[]>([]),[recordIds,setRecordIds]=useState<Record<string,string>>({});
  const [text,setText]=useState(''),[runs,setRuns]=useState<Run[]>([]),[current,setCurrent]=useState<Run|null>(null),[busy,setBusy]=useState(false),[error,setError]=useState('');
  const [historyRevision,setHistoryRevision]=useState(0);
  const [providers,setProviders]=useState<any[]>([]),[analytics,setAnalytics]=useState<any>(null),[showLogs,setShowLogs]=useState(false);
  const [provider,setProvider]=useState('local');
  const [fallbackProvider,setFallbackProvider]=useState('');
  const pendingFallback=!!current&&['needs_clarification','awaiting_approval'].includes(current.status);
  const fallbackChoice=pendingFallback?((current?.result as any)?.request?.fallback_provider||''):fallbackProvider;
  const [selectedModule,setSelectedModule]=useState(params.get('module')||'CRM');
  const [mode,setMode]=useState<'auto'|'summary'>('auto');
  const [memories,setMemories]=useState<{id:number;text:string;category:string}[]>([]),[memoryText,setMemoryText]=useState('');
  useEffect(()=>{let active=true;setMemories([]);if(selectedModule!=='PMS')api.get(`${ROOT}/memories`,{params:{module:selectedModule,workspace_id:workspace||undefined}}).then(r=>{if(active)setMemories(r.data.items||[]);}).catch(()=>{});return()=>{active=false;};},[selectedModule,workspace,current?.id,current?.status,scopeRevision]);
  async function reloadMemory(){const r=await api.get(`${ROOT}/memories`,{params:{module:selectedModule,workspace_id:workspace||undefined}});setMemories(r.data.items);}
  const [project,setProject]=useState(params.get('project')||''),[projects,setProjects]=useState<any[]>([]),[tasks,setTasks]=useState<any[]>([]),[selectedTasks,setSelectedTasks]=useState<number[]>([]);
  const [contextOpen,setContextOpen]=useState(!params.get('project'));
  const [voice,setVoice]=useState(false),[listening,setListening]=useState(false),[revision,setRevision]=useState(false);
  const speech=useRef<any>(null);
  const projectWorkspace=useRef(workspace);
  useEffect(()=>{let active=true;if(projectWorkspace.current!==workspace){setProject('');projectWorkspace.current=workspace;}setTasks([]);setSelectedTasks([]);api.get('/project-management/projects').then(r=>{if(active)setProjects((Array.isArray(r.data)?r.data:r.data.items||[]).filter((p:any)=>(p.workspace_id??null)===(workspace?Number(workspace):null)));}).catch(()=>{if(active)setProjects([]);});return()=>{active=false;};},[workspace,scopeRevision]);
  useEffect(()=>{let active=true;setSelectedTasks([]);setTasks([]);if(project)api.get(`/ai-operator/local-context`,{params:{project_id:project}}).then(r=>{if(active)setTasks(r.data.tasks||[]);}).catch(e=>{if(active)setError(errorText(e));});return()=>{active=false;};},[project,scopeRevision]);
  useEffect(()=>()=>speech.current?.abort(),[]);
  function microphone(){if(listening){speech.current?.stop();return;}const Recognition=(window as any).SpeechRecognition||(window as any).webkitSpeechRecognition;if(!Recognition){setError('Voice recognition is unavailable in this browser. You can type your command.');return;}const rec=new Recognition();speech.current=rec;rec.lang=navigator.language||'en-IN';rec.interimResults=false;rec.onresult=(event:any)=>{const transcript=event.results[0][0].transcript;setText(old=>[old,transcript].filter(Boolean).join(' '));setVoice(true);};rec.onerror=()=>{setError('Microphone capture stopped. Check browser microphone permission.');setListening(false);};rec.onend=()=>setListening(false);try{rec.start();setListening(true);}catch{setListening(false);setError('Could not start the microphone.');}}
  const pendingRequest=useRef<{fingerprint:string;key:string}|null>(null);
  const reads=tools.filter(t=>!t.approval_required&&t.module===selectedModule);
  const writes=tools.filter(t=>t.approval_required&&t.module===selectedModule);
  async function refresh(){const epoch=scopeEpoch.current;const r=await api.get(`${ROOT}/runs`,{params:{workspace_id:workspace||undefined}});if(epoch===scopeEpoch.current){setRuns(r.data.items);setHistoryRevision(value=>value+1);}}
  useEffect(()=>{api.get(`${ROOT}/tools`).then(r=>setTools(r.data.tools)).catch(e=>setError(errorText(e)));},[]);
  useEffect(()=>{let active=true;api.get('/project-management/workspaces').then(r=>{if(active)setWorkspaces(r.data);}).catch(()=>{});return()=>{active=false;};},[scopeRevision]);
  useEffect(()=>{let active=true;setCurrent(null);setRuns([]);setSources([]);setError('');
    api.get(`${ROOT}/runs`,{params:{workspace_id:workspace||undefined}}).then(r=>{if(active)setRuns(r.data.items);}).catch(e=>{if(active)setError(errorText(e));});
    api.get('/ai-operator/suite/providers',{params:{workspace_id:workspace||undefined}}).then(r=>{if(active)setProviders(r.data.items);}).catch(()=>{if(active)setProviders([]);});
    return()=>{active=false;};
  },[workspace,scopeRevision]);
  useEffect(()=>{if(!current||!['planning','queued','executing','waiting_pms','cancelling'].includes(current.status))return;const id=current.id;let active=true;
    const timer=setInterval(()=>{api.get(`${ROOT}/runs/${id}`).then(r=>{if(active){setCurrent(r.data);setRuns(old=>old.map(x=>x.id===id?r.data:x));}}).catch(()=>{});},2000);
    return()=>{active=false;clearInterval(timer);};
  },[current?.id,current?.status]);
  async function postInScope(url:string,data?:unknown,options?:any){const epoch=scopeEpoch.current;const response=await api.post(url,data,options);if(epoch!==scopeEpoch.current)throw new Error('Scope changed');return response;}
  async function act(fn:()=>Promise<void>){setBusy(true);setError('');try{await fn();}catch(e){setError(errorText(e));}finally{setBusy(false);}}
  function newConversation(){setCurrent(null);setText('');setRevision(false);setSources([]);setRecordIds({});setSelectedTasks([]);setVoice(false);pendingRequest.current=null;}
  async function send(){
    if(/^(?:please\s+)?(?:(?:start|begin|open)\s+(?:a\s+)?(?:new|fresh|separate)|new)\s+(?:conversation|chat|request)[.!? ]*$/i.test(text.trim())){newConversation();return;}

    if(current?.status==='awaiting_approval' && /^(?:yes|approve|confirm|go ahead|do it|yes proceed|yes do it|please go ahead|approve this action|approve the displayed plan|I confirm this request|proceed exactly as reviewed|I approve the exact reviewed action|confirmed proceed with this draft)[.! ]*$/i.test(text.trim())){
      await act(async()=>{const r=await postInScope(`${ROOT}/runs/${current.id}/approve`,{plan_hash:current.plan_hash});setCurrent(r.data);setText('');await refresh();});return;
    }

    const radarIntent=parseRadarRequest(text);
    if(radarIntent){
      setArtifactRequest(old=>({id:old.id+1,...radarIntent}));setArtifactReply(project?'Opened Deadline Radar beside this chat using current project tasks.':'Opened Deadline Radar. Choose a project in Context to connect live tasks.');setText('');return;
    }
    await act(async()=>{
    const epoch=scopeEpoch.current;
    const context=sources.map(name=>{const t=tools.find(t=>t.name===name)!;const id=recordIds[name];if(t.record_id_required&&(!id||!/^\d+$/.test(id)))throw Error('Choose a valid existing record ID.');const now=new Date();const payload:Record<string,unknown>=name.endsWith('.report')?{entity:t.module==='HRMS'?'leave':t.module==='SRM'?'invoices':'tasks',...(t.module==='PMS'&&project?{project_id:Number(project)}:{})}:name==='hrms.team_availability'?{year:now.getFullYear(),month:now.getMonth()+1}:name==='hrms.pending_leave'?{status:'Pending'}:{};return {tool:name,...(id?{record_id:Number(id)}:{}),payload};});
    const continuing=current?.status==='needs_clarification'||revision||(provider==='local'&&current?.status==='awaiting_approval');
    const body={text,workspace_id:workspace?Number(workspace):null,context:continuing?[]:context,mode,module:continuing?(current?.result?.request?.module||selectedModule):selectedModule,provider,...(provider!=='local'&&fallbackChoice?{fallback_provider:fallbackChoice}:{}),timezone:Intl.DateTimeFormat().resolvedOptions().timeZone,input_mode:voice?'voice':'text',...(continuing&&current?{parent_run_id:current.id}:{project_id:project?Number(project):null,task_ids:selectedTasks})};
    const fingerprint=JSON.stringify(body);
    if(pendingRequest.current?.fingerprint!==fingerprint)pendingRequest.current={fingerprint,key:crypto.randomUUID()};
    const result=await postInScope(`${ROOT}/commands`,{request_key:pendingRequest.current!.key,...body},{timeout:90000});
    if(epoch!==scopeEpoch.current)return;
    pendingRequest.current=null;
    setCurrent(result.data);if(result.data.status!=='failed'){setText('');setVoice(false);setRevision(false);}await refresh();
  });}
  async function prepareNative(summary:string,module:string,steps:{tool:string;record_id?:number;payload:Record<string,unknown>}[],origin?:{commitment_id:number;candidate_id:number}){
    await act(async()=>{
      const body={...origin,text:summary,module,provider:'local',mode:'auto',workspace_id:workspace?Number(workspace):null,local_plan:{summary,steps},timezone:Intl.DateTimeFormat().resolvedOptions().timeZone};
      const fingerprint=JSON.stringify(body);
      if(pendingRequest.current?.fingerprint!==fingerprint)pendingRequest.current={fingerprint,key:crypto.randomUUID()};
      const response=await postInScope(`${ROOT}/commands`,{...body,request_key:pendingRequest.current!.key});
      pendingRequest.current=null;setCurrent(response.data);setRevision(false);await refresh();
    });
  }
  async function usage(){setShowLogs(true);await act(async()=>{const r=await api.get('/ai-operator/suite/analytics',{params:{workspace_id:workspace||undefined}});setAnalytics(r.data);});}
  async function retryPlanning(choice:'original'|'local'){
    if(!current)return;
    const source=current;
    await act(async()=>{
      const fingerprint=`retry-planning:${source.id}:${choice}`;
      if(pendingRequest.current?.fingerprint!==fingerprint)pendingRequest.current={fingerprint,key:crypto.randomUUID()};
      const response=await postInScope(`${ROOT}/runs/${source.id}/retry-planning`,{request_key:pendingRequest.current.key,provider:choice},{timeout:90000});
      pendingRequest.current=null;setCurrent(response.data);setRevision(false);setText('');
      if(choice==='local')setProvider('local');
      await refresh();
    });
  }
  async function exportReceipt(){
    if(!current)return;
    const id=current.id;
    await act(async()=>{
      const epoch=scopeEpoch.current;
      const response=await api.get(`${ROOT}/runs/${id}/receipt`,{responseType:'blob'});
      if(epoch!==scopeEpoch.current)return;
      const url=URL.createObjectURL(response.data),link=document.createElement('a');
      link.href=url;link.download=`action-agent-receipt-${id}.json`;document.body.appendChild(link);link.click();link.remove();
      window.setTimeout(()=>URL.revokeObjectURL(url),1000);
    });
  }
  const selectedProvider=providers.find(p=>p.provider===provider);
  const conversation:Run[]=[];const seenTurns=new Set<number>();let ancestor=current;
  while(ancestor && !seenTurns.has(ancestor.id) && conversation.length<20){seenTurns.add(ancestor.id);conversation.unshift(ancestor);const parentId=ancestor.result?.request?.parent_run_id;ancestor=parentId?(runs.find(r=>r.id===parentId)||null):null;}
  return <div className="mx-auto max-w-7xl space-y-6 pb-10" data-testid="suite-operator">
    <div className="ai-workspace-intro"><div><span className="ai-eyebrow">BUSINESS SUITE · AI WORKSPACE</span><h1>Ask. Review. Get work done.</h1><p>Tell the operator what to do. Answer follow-up questions, review the exact action, and track its execution.</p></div><div className="flex gap-3"><button type="button" className="rounded-lg border px-3 py-2 text-sm" disabled={busy} onClick={newConversation}>New conversation</button><Link to="/power-apps/connectors">Connections</Link></div></div>
    <details className="rounded-xl border p-4"><summary className="cursor-pointer text-sm font-medium">Workspace & provider settings</summary><header className="pt-4">
      <div className="flex flex-wrap items-center justify-between gap-4"><div><p className="mb-2 flex items-center gap-2 text-sm text-emerald-700 dark:text-emerald-300"><Sparkles size={18}/> AI AGENT · BUSINESS SUITE</p><h1 className="text-3xl font-semibold tracking-tight">One request. Connected work.</h1><p className="mt-2 max-w-2xl text-muted-foreground">Plan, remember and execute connected work across HR, sales, finance and projects. Choose OpenAI, Gemini or local rules using the same reviewed action flow.</p></div><ShieldCheck className="text-emerald-600" size={42}/></div>
      <div className="mt-5 flex flex-wrap items-center gap-4"><label className="text-sm">Workspace <NativeSelect aria-label="Suite workspace" className="ml-2 rounded-lg border bg-background p-2" value={workspace} disabled={busy} onChange={e=>{setWorkspace(e.target.value);setArtifactReply('');setArtifactRequest({id:0});setParams(old=>{const next=new URLSearchParams(old);next.delete('project');if(e.target.value)next.set('workspace',e.target.value);else next.delete('workspace');next.delete('workspace_id');return next;});}}><option value="">Company / personal</option>{workspaces.map(w=><option key={w.id} value={w.id}>{w.name}</option>)}</NativeSelect></label><span className="text-sm">{provider==='local'?'Local intelligence · no cloud requests':provider==='auto'?'Measured routing · requires reviewed project outcomes':selectedProvider?.enabled&&selectedProvider?.data_sharing_allowed?`${selectedProvider.model} · configured`:'Selected cloud provider needs configuration'}</span><Link className="text-sm text-emerald-700 underline dark:text-emerald-300" to={`/ai-agents/providers/${['local','auto'].includes(provider)?'openai':provider}${workspace?`?workspace=${workspace}`:''}`}>Provider settings</Link><button className="ml-auto text-sm underline" onClick={()=>void usage()}>Usage & request logs</button></div>
      <p className="mt-3 text-xs text-muted-foreground">Workspace controls the provider and PMS project scope. HRMS, CRM, SRM and FAM keep their existing company, employee and role permissions. OpenAI and Claude remain pending.</p>
    </header></details>
    {error&&<p role="alert" className="rounded-lg border border-red-300 bg-red-50 p-3 text-red-800">{error}</p>}
    <details className="ai-workspace-context" open={contextOpen} onToggle={event=>setContextOpen(event.currentTarget.open)}><summary>Context · {project?projects.find(p=>String(p.id)===project)?.name||`Project ${project}`:"Choose a project"} · {selectedModule}</summary>
      <aside className="space-y-4">{selectedModule!=='PMS'&&<section className="rounded-xl border bg-card p-4" aria-label="Module memory"><h2 className="font-semibold">{selectedModule} memory</h2><p className="mt-2 text-xs text-muted-foreground">Private to you and this workspace. Included only when this module is in context. Do not store credentials or sensitive employee data.</p><div className="mt-3 max-h-60 space-y-3 overflow-auto">{memories.map(m=><div key={m.id} className="rounded border p-3 text-sm"><p className="whitespace-pre-wrap break-words">{m.text}</p><button disabled={busy} className="mt-2 text-xs underline" onClick={()=>void act(async()=>{await api.delete(`${ROOT}/memories/${m.id}`);await reloadMemory();})}>Forget memory</button></div>)}</div><textarea aria-label="Module memory text" className="mt-3 w-full rounded border bg-background p-2 text-sm" rows={2} maxLength={2000} value={memoryText} onChange={e=>setMemoryText(e.target.value)} placeholder="A preference or decision to remember"/><Button type="submit" variant="outline" disabled={busy||!memoryText.trim()} className="mt-2 rounded border px-3 py-2 text-sm" onClick={()=>void act(async()=>{await postInScope(`${ROOT}/memories`,{module:selectedModule,workspace_id:workspace?Number(workspace):null,text:memoryText,category:'preference'});setMemoryText('');await reloadMemory();})}>Save memory</Button></section>}<section className="rounded-xl border bg-card p-4"><h2 className="font-semibold">Project intelligence</h2><label className="mt-3 block text-sm">Project<NativeSelect aria-label="Agent project" className="mt-2 w-full rounded border bg-background p-2" value={project} disabled={busy} onChange={e=>{setProject(e.target.value);setCurrent(null);setRevision(false);setArtifactReply('');setParams(old=>{const next=new URLSearchParams(old);if(e.target.value)next.set('project',e.target.value);else next.delete('project');return next;});}}><option value="">Choose a project / create new</option>{projects.map(p=><option key={p.id} value={p.id}>{p.name}</option>)}</NativeSelect></label>{project&&<><p className="my-3 text-xs text-muted-foreground">Includes memory, calendar, collaborators, sprints and execution history. Select tasks for follow-up references.</p><div className="max-h-56 space-y-2 overflow-auto">{tasks.map(t=><label key={t.id} className="flex gap-2 text-sm"><input type="checkbox" aria-label={`Select ${t.task_key||t.title}`} checked={selectedTasks.includes(t.id)} disabled={selectedTasks.length>=25&&!selectedTasks.includes(t.id)} onChange={e=>setSelectedTasks(old=>e.target.checked?[...old,t.id]:old.filter(id=>id!==t.id))}/><span>{t.task_key} {t.title}</span></label>)}</div><Link className="mt-3 block text-sm underline" to={`/pms/assistant?project=${project}`}>PMS Assistant Studio</Link></>}</section><section className="rounded-xl border bg-card p-4"><h2 className="font-semibold">Choose context</h2><p className="mt-1 text-xs text-muted-foreground">Selected sources, module memory and project context are sent to the LLM. With no sources selected, the focused module’s reference lists are included. Up to 6 sources, 50 records each.</p><div className="my-4 flex flex-wrap gap-2">{modules.map(m=><button key={m} className={`rounded-lg border px-3 py-2 text-xs ${selectedModule===m?'bg-emerald-700 text-white':'bg-background'}`} onClick={()=>setSelectedModule(m)}>{m}</button>)}</div>{reads.map(t=><div className="mb-3" key={t.name}><label className="flex gap-2 text-sm"><input type="checkbox" checked={sources.includes(t.name)} disabled={!sources.includes(t.name)&&sources.length>=6} onChange={e=>setSources(old=>e.target.checked?[...old,t.name]:old.filter(n=>n!==t.name))}/><span>{t.name.split('.').slice(1).join(' ').replace(/_/g,' ')}<small className="mt-1 block text-muted-foreground">{t.description}</small></span></label>{sources.includes(t.name)&&t.record_id_required&&<input className="mt-2 w-full rounded border bg-background p-2 text-sm" aria-label={`${t.name} record ID`} placeholder="Existing record ID" value={recordIds[t.name]||''} onChange={e=>setRecordIds({...recordIds,[t.name]:e.target.value})}/>}</div>)}</section>
      <section className="rounded-xl border bg-card p-4"><h2 className="font-semibold">Available actions · {selectedModule}</h2><ul className="mt-3 space-y-3 text-sm">{writes.map(t=><li key={t.name}><strong>{t.name.split('.').slice(1).join(' ').replace(/_/g,' ')}</strong><p className="text-xs text-muted-foreground">{t.description}</p></li>)}</ul></section>
      <RequestHistory<Run> key={`history:${scopeRevision}:${workspace}`} workspace={workspace} revision={historyRevision} busy={busy} onSelect={run=>{setCurrent(run);setRevision(false);setText('');pendingRequest.current=null;}}/></aside></details>
      <div className="ai-workspace-layout">
      <main className="min-w-0 space-y-4"><DailyBriefing workspace={workspace} project={project} onDraft={(prompt,module)=>{setCurrent(null);setRevision(false);setSources([]);setSelectedModule(module);setText(prompt);}}/><section className="rounded-xl border bg-card p-5"><div className="flex items-center justify-between gap-3"><h2 className="text-lg font-semibold">Your conversation</h2><Button type="submit" variant="default" disabled={busy} className="text-xs underline" onClick={()=>{setCurrent(null);setRevision(false);setText('');setArtifactReply('');}}>New request</Button></div><Button type="submit" variant="default" className="mt-3 rounded-full border px-3 py-2 text-xs" onClick={()=>{setArtifactRequest(old=>({id:old.id+1}));setArtifactReply(project?'Deadline Radar is ready in Preview.':'Choose a project in Context to connect Deadline Radar.');}}>Create Deadline Radar</Button><p className="mt-2 text-sm text-muted-foreground">Working with {selectedModule}. Follow-ups retain the original sources, record IDs and completed receipts.</p><label className="mt-3 block text-sm">Assistant <NativeSelect aria-label="Assistant provider" className="ml-2 rounded border bg-background p-2" value={provider} disabled={busy} onChange={e=>{setProvider(e.target.value);setFallbackProvider('');}}><option value="local">Local intelligence · no cloud</option><option value="auto">Measured routing · reviewed outcomes</option><option value="openai">OpenAI API</option><option value="gemini">Gemini API</option><option value="claude">Claude API</option></NativeSelect></label><FallbackChoice primary={provider} value={fallbackChoice} providers={providers} disabled={busy||pendingFallback} onChange={setFallbackProvider}/>{provider==='local'&&<p className="mt-2 text-xs text-muted-foreground">Local intelligence supports module commands such as “check todays reminder”, “what are todays jobs”, task drafts and reviewed lead-message previews. Open the command library for 120 examples per module. Unknown or incomplete requests ask for details.</p>}<label className="mt-3 block text-sm">Request type <NativeSelect aria-label="Suite request type" disabled={busy} className="ml-2 rounded border bg-background p-2" value={mode} onChange={e=>setMode(e.target.value as 'auto'|'summary')}><option value="auto">Answer or prepare actions</option><option value="summary">Summary only · no actions</option></NativeSelect></label>{revision&&<p className="mt-3 text-sm">Continue this request or describe your edits. The original project and task selection are retained; new actions need approval.</p>}<textarea aria-label="Suite command" disabled={busy} className="mt-4 w-full rounded-xl border bg-background p-4 text-sm" rows={3} maxLength={6000} value={text} onChange={e=>setText(e.target.value)} placeholder={'Create a Deadline Radar\nOr ask the operator to review selected tasks and prepare changes.'}/><div className="mt-3 flex flex-wrap items-center justify-between gap-3"><p className="text-xs text-muted-foreground">{sources.length} sources / {selectedTasks.length} selected tasks · multi-step actions require approval</p><button type="button" aria-label={listening?'Stop microphone':'Voice command'} aria-pressed={listening} disabled={busy} className="inline-flex items-center gap-2 rounded-lg border p-2 text-sm" onClick={microphone}>{listening?<MicOff size={16}/>:<Mic size={16}/>} {listening?'Stop':'Dictate'}</button>{voice&&<span className="text-xs">Editable voice transcript</span>}<button className="inline-flex items-center gap-2 rounded-lg bg-emerald-700 px-4 py-2 text-sm font-medium text-white disabled:opacity-50" disabled={busy||!text.trim()||(provider!=='local'&&provider!=='auto'&&(!selectedProvider?.enabled||!selectedProvider?.data_sharing_allowed)&&!parseRadarRequest(text))} onClick={()=>void send()}>{busy?<Loader2 className="animate-spin" size={16}/>:<Send size={16}/>}Send</button></div></section>
      <NativeOperations key={`${scopeRevision}:${workspace}:${project}`} workspace={workspace} project={project} busy={busy} onPrepare={prepareNative}/>
      <FollowThroughPanel key={`follow:${scopeRevision}:${workspace}:${project}`} workspace={workspace} project={project} onPrepare={prepareNative}/>
      <OperationsPanel key={`operations:${scopeRevision}:${workspace}:${project}`} workspace={workspace} project={project}/>
      {conversation.length>1&&<section className="space-y-3 rounded-xl border p-4" aria-label="Action conversation"><h2 className="font-semibold">Action conversation</h2>{conversation.slice(0,-1).map(turn=><div key={turn.id} className="space-y-1 border-b pb-3"><p className="text-sm"><strong>You:</strong> {turn.command}</p><p className="text-sm"><strong>Assistant:</strong> {turn.plan?.question||turn.plan?.summary}</p></div>)}</section>}
      <LocalNlpPanel key={`local:${scopeRevision}:${workspace}:${project}`} module={selectedModule} onUse={command=>{const module=command.split(':',1)[0];if(['CRM','PMS','Sales','HRMS','FAM','Inventory'].includes(module))setSelectedModule(['Sales','Inventory'].includes(module)?'SRM':module);setCurrent(null);setRevision(false);setProvider('local');setSources([]);setRecordIds({});setText(command);}}/>
      <LocalAnswer value={(current?.result as any)?.local_nlp}/>
      {(current?.result as any)?.routing && <p className="rounded border p-3 text-sm">Measured routing selected {(current?.result as any).routing.selected_provider} / {(current?.result as any).routing.selected_model}. {(current?.result as any).routing.policy}</p>}
      <FallbackAttempts value={(current?.result as any)?.provider_routing}/>
      <TaskRoutingBasis value={(current?.result as any)?.routing} fallbackUsed={(current?.result as any)?.provider_routing?.fallback_used}/>
      {artifactReply&&<p role="status" className="rounded-xl border bg-muted p-4 text-sm">{artifactReply}</p>}
      {current&&<section className="space-y-4 rounded-xl border bg-card p-5" aria-label="Suite plan review"><div className="flex items-center gap-2 text-sm text-emerald-700 dark:text-emerald-300">{current.status==='succeeded'?<CheckCircle2 size={18}/>:<Clock3 size={18}/>} Request #{current.id} · {current.status.replace(/_/g,' ')}</div><p className="rounded-lg bg-muted p-3 text-sm whitespace-pre-wrap">{current.command}</p><p className="whitespace-pre-wrap text-sm leading-7">{current.plan?.summary||'Planning request'}</p>{current.plan?.question&&<p className="rounded-lg bg-muted p-4 font-medium">{current.plan.question}</p>}{current.result?.planning_issue&&<p className="text-sm">{current.result.planning_issue}</p>}{current.error_code&&<p role="alert" className="text-sm text-red-600">{current.error_code}. Completed receipts are retained. An uncertain write needs reconciliation before another attempt.</p>}
        {current.result?.evidence_note&&!current.result.citations?.length&&<p className="text-xs text-muted-foreground">{current.result.evidence_note}</p>}
        {!!current.result?.citations?.length&&<details open><summary className="cursor-pointer text-sm font-medium">Answer sources</summary><div className="mt-3"><EvidenceLinks sources={current.result.citations}/><p className="mt-2 text-xs text-muted-foreground">{current.result.evidence_note}</p></div></details>}
        {current.plan?.steps.map((s,i)=><div className="rounded-lg border p-4" key={i}><h3 className="text-sm font-semibold">{i+1}. {s.tool.replace(/[._]/g,' ')}{s.record_id?` · record ${typeof s.record_id==='object'?JSON.stringify(s.record_id):s.record_id}`:''}</h3><dl className="mt-3 grid gap-2 text-sm sm:grid-cols-2">{Object.entries(s.payload).filter(([key])=>!['preview_token','request_id','request_key','expected_version','expected_revision'].includes(key)).map(([k,v])=><div key={k}><dt className="text-xs text-muted-foreground">{k.replace(/_/g,' ')}</dt><dd className="break-words whitespace-pre-wrap"><Value value={v}/></dd></div>)}</dl></div>)}
        {Object.entries(current.pms_previews||{}).map(([position,preview])=><details key={position} className="rounded-lg border p-3"><summary className="cursor-pointer text-sm font-medium">PMS impact / step {position}</summary><div className="mt-3 max-h-80 overflow-auto break-words text-sm"><Value value={preview.impact||preview}/></div></details>)}{current.receipts.map(r=><p key={r.step} className="flex items-center gap-2 text-sm"><CheckCircle2 size={16} className="text-emerald-600"/>Step {r.step}: {r.tool} · {r.pms_run_id?`PMS execution #${r.pms_run_id}`:r.delivery_counts?Object.entries(r.delivery_counts).map(([status,count])=>`${count} ${status}`).join(', '):r.record_id?`saved record #${r.record_id}`:r.status}</p>)}
        {!!current.plan?.steps.length&&<p className="text-xs text-muted-foreground">Steps commit independently. If a later step stops, completed work remains saved. An unknown outcome is never automatically repeated.</p>}
        <CompactActions className="flex flex-wrap gap-3">{current.receipts.some(receipt=>receipt.status==='succeeded')&&<button disabled={busy} className="rounded border px-4 py-2 text-sm" onClick={()=>void exportReceipt()}>Download execution receipt</button>}{current.status==='failed'&&current.result?.can_retry_planning&&<><button disabled={busy} className="rounded border px-4 py-2 text-sm" onClick={()=>void retryPlanning('original')}>Retry planning</button>{current.result.request?.module!=='FAM'&&current.result.request?.provider!=='local'&&<button disabled={busy} className="rounded border px-4 py-2 text-sm" onClick={()=>void retryPlanning('local')}>Try local planning</button>}</>}{['awaiting_approval','answered','succeeded'].includes(current.status)&&<button disabled={busy} className="rounded border px-4 py-2 text-sm" onClick={()=>{setRevision(true);setText('');}}>{current.status==='awaiting_approval'?'Revise plan':'Follow up'}</button>}{current.can_resume&&<button disabled={busy} className="rounded border px-4 py-2 text-sm" onClick={()=>void act(async()=>{const r=await postInScope(`${ROOT}/runs/${current.id}/resume`,{plan_hash:current.plan_hash});setCurrent(r.data);await refresh();})}>Resume from checkpoint</button>}{current.status==='awaiting_approval'&&<Button type="submit" variant="outline" disabled={busy} className="rounded-lg bg-emerald-700 px-4 py-2 text-sm font-semibold text-white" onClick={()=>void act(async()=>{const r=await postInScope(`${ROOT}/runs/${current.id}/approve`,{plan_hash:current.plan_hash});setCurrent(r.data);await refresh();})}>Approve these exact actions</Button>}{['awaiting_approval','queued','executing','waiting_pms','paused'].includes(current.status)&&<button disabled={busy} className="rounded-lg border px-4 py-2 text-sm" onClick={()=>void act(async()=>{const r=await postInScope(`${ROOT}/runs/${current.id}/cancel`);setCurrent(r.data);await refresh();})}>Cancel remaining work</button>}</CompactActions>
      </section>}
      {showLogs&&<section className="rounded-xl border bg-card p-5"><h2 className="font-semibold">Usage & request logs</h2><p className="mt-2 text-xs text-muted-foreground">{analytics?.cost_note||'Administrator access is required to view scoped usage logs.'}</p><div className="mt-4 space-y-3">{analytics?.logs?.slice(0,25).map((l:any)=><div key={l.id} className="flex flex-wrap gap-3 rounded border p-3 text-xs"><strong>#{l.id} · {l.provider} · {l.module}</strong><span>{l.purpose} · {l.status}</span><span>{l.input_tokens??'?'} input / {l.output_tokens??'?'} output tokens</span><span>{l.duration_ms}ms</span><span>{l.estimated_cost==null?'Cost unknown':`$${Number(l.estimated_cost).toFixed(6)} estimated`}</span>{l.error_code&&<span>{l.error_code}</span>}</div>)}</div></section>}
      </main>
      <AIWorkspacePanel key={`${scopeRevision}:${workspace}:${project}`} workspace={workspace} project={project} request={artifactRequest} onCreated={()=>setArtifactReply('Deadline Radar opened. Filter, select tasks or save the artifact in Preview.')} onAsk={(ids,prompt)=>{setSelectedModule('PMS');setSelectedTasks(ids);setSources([]);setCurrent(null);setRevision(false);setText(prompt);setArtifactReply('Selected tasks are attached to your next message. Review the request, then send it to the operator.');requestAnimationFrame(()=>document.querySelector<HTMLTextAreaElement>('[aria-label="Suite command"]')?.focus());}}/>
    </div>
  </div>;
}
