import { useEffect, useRef, useState } from 'react';
import { Link } from 'react-router-dom';
import { api } from '@/services/api';
import { Button } from '@/components/ui/button';
import { NativeSelect } from '@/components/ui/native-select';

export function LocalAnswer({ value }: { value: any }) {
  if(!value)return null;
  return <section aria-label="Local command result" className="space-y-3 rounded border p-3">
    <p className="text-xs text-muted-foreground">Local intelligence · {value.module} · {value.intent} · no cloud call. Reads cover authorized samples.</p><p className="text-xs text-muted-foreground">{value.model}{value.neural_prediction?.used && ' · neural intent selected'}</p>
    {value.kind==='message_preview' && <><p className="text-sm">Message preview only: {value.preview.eligible} eligible; {value.preview.blocked} blocked. Nothing sent.</p><p className="text-sm">Channel: {value.draft.channel} · Subject: {value.draft.subject}</p><blockquote className="whitespace-pre-wrap border-l-2 pl-3 text-sm">{value.draft.body}</blockquote>{value.preview.items?.map((row:any)=><p key={row.key || row.id} className="text-sm">{row.name || `Lead #${row.id}`} · {row.destination || 'no destination'} · {row.eligible?'eligible':row.reason}</p>)}<p className="text-xs text-muted-foreground">{value.preview.channel_note}</p><p className="text-sm">Review and approve the exact send action below. No other page is needed.</p></>}
    {value.kind==='reminders' && <>{value.items?.map((row:any)=><p className="text-sm" key={row.id}><Link className="underline" to={row.href}>{row.title}</Link> · {new Date(row.due_at).toLocaleString()}</p>)}{value.limited&&<p className="text-xs">Reminder scan is partial.</p>}{value.unavailable>0&&<p className="text-xs">{value.unavailable} source records are unavailable under current access.</p>}</>}
    {value.kind==='jobs' && <>{value.items?.map((row:any)=><p className="text-sm" key={`${row.module}:${row.record_id}`}><Link className="underline" to={row.source.href}>{row.title}</Link> · {row.reasons.join(', ')}</p>)}{value.source_coverage?.map((row:any,index:number)=><p className="text-xs text-muted-foreground" key={index}>{row.tool}: {row.status}</p>)}</>}
    {value.data && <details><summary className="cursor-pointer text-sm">Inspect authorized result and coverage</summary><pre className="max-h-96 overflow-auto whitespace-pre-wrap text-xs">{JSON.stringify(value.data,null,2)}</pre></details>}
  </section>;
}

const core = ['CRM', 'PMS', 'Sales', 'HRMS'];
type Example = { text:string; intent:string };
type Catalog = {
  type:string;
  modules:Record<string,{commands:number}>;
  topic_modules:Record<string,{preview_only:boolean; topics:string[]}>;
  examples:Example[];
};

export default function LocalNlpPanel({ module, onUse }: { module:string; onUse:(text:string)=>void }) {
  const [catalog,setCatalog] = useState<Catalog>();
  const [selected,setSelected] = useState(module==='SRM'?'Sales':core.includes(module)||module==='FAM'?module:'CRM');
  const [search,setSearch] = useState('');
  const [error,setError] = useState('');
  const [suggestion,setSuggestion] = useState('');
  const epoch=useRef(0);
  useEffect(()=>()=>{epoch.current++;},[]);
  const topic = catalog?.topic_modules?.[selected];
  const options = Array.from(new Set([...core,selected,...Object.keys(catalog?.topic_modules || {})]));
  async function load(name:string) {
    const current=++epoch.current;
    setError(''); setSelected(name); setSearch(''); setSuggestion('');
    setCatalog(old=>old && {...old, examples:[]});
    try {
      const response=await api.get<Catalog>('/ai-operator/suite/local-model',{params:{module:name}});
      if(current===epoch.current) setCatalog(response.data);
    } catch { if(current===epoch.current) setError('Unable to load local examples in this scope.'); }
  }
  async function preview(text:string) {
    const current=++epoch.current;
    setError(''); setSuggestion('');
    try {
      const {data}=await api.post<{intent:string|null}>('/ai-operator/suite/local-topic',{module:selected,text},{readOnlyPreview:true});
      if(current===epoch.current) setSuggestion(data.intent ? 'Suggested topic · '+data.intent.replace(/_/g,' ') : 'No confident match. Try a single read request.');
    } catch { if(current===epoch.current) setError('Offline topic preview is unavailable.'); }
  }
  return <details className="rounded-lg border p-3" onToggle={e=>{if(e.currentTarget.open&&!catalog) void load(selected);}}>
    <summary className="cursor-pointer font-medium">Local command library</summary>
    <div className="mt-3 space-y-3">
      <div className="flex flex-wrap gap-2">
        <NativeSelect aria-label="Local example module" value={selected} onChange={e=>void load(e.target.value)} className="rounded border bg-background p-2 text-sm">
          {options.map(name=><option key={name}>{name}</option>)}
        </NativeSelect>
        <Button type="button" variant="outline" onClick={()=>void load(selected)}>Load local command examples</Button>
        <input aria-label="Search local command examples" className="rounded border bg-background p-2 text-sm" placeholder={topic?'Try a read request':'Search command or intent'} value={search}
          onChange={e=>{epoch.current++;setSuggestion('');setSearch(e.target.value);}}/>
        {topic && <Button type="button" disabled={!search.trim()||search.length>1000} onClick={()=>void preview(search)}>Preview topic</Button>}
      </div>
      {error&&<p role="alert" className="text-sm text-destructive">{error}</p>}
      {suggestion&&<p role="status">{suggestion}</p>}
      {topic ? <p className="text-xs">{topic.preview_only?'Topic preview only. No records are read or changed.':'Choose an example to prepare an authorized, read-only request.'}</p>
        : catalog && <p className="text-xs">{catalog.type} · {catalog.modules[selected]?.commands ?? 0} examples</p>}
      <div className="grid max-h-80 gap-2 overflow-auto sm:grid-cols-2">
        {catalog?.examples.filter(row=>topic || (row.text+' '+row.intent).toLowerCase().includes(search.toLowerCase())).map(row=>
          <button key={row.text} type="button" className="rounded border p-2 text-left text-sm hover:bg-muted" onClick={()=>{
            if(!topic?.preview_only) return onUse(row.text);
            const text=row.text.slice(selected.length+2);
            setSearch(text); void preview(text);
          }}>{row.text}<span className="block text-xs text-muted-foreground">{row.intent}</span></button>)}
      </div>
    </div>
  </details>;
}
