import {useEffect, useRef, useState, type FormEvent} from "react";
import {Check, ChevronRight, Copy, Monitor, Plus, RotateCcw, Server, Settings2, Trash2, TriangleAlert, X} from "lucide-react";
import {active, bytes, time, type Host, type Snapshot} from "./data";

declare const __PROBES__: {linux:string,windows:string};
const root = "https://" + __FSWL_DOMAIN__ + "/monitor/";
const commands = {
  Linux: "curl -fsS "+root+"fswl-agent.py -o /root/fswl-agent.py && echo '"+__PROBES__.linux+"  /root/fswl-agent.py' | sha256sum -c - && python3 /root/fswl-agent.py",
  Windows: "$p = Join-Path $HOME 'fswl-agent.ps1'; Invoke-WebRequest -UseBasicParsing '"+root+"fswl-agent.ps1' -OutFile $p -ErrorAction Stop; if ((Get-FileHash $p).Hash -ne '"+__PROBES__.windows+"') { throw 'SHA256 mismatch' }; & $p"
};
type Invite = {name:string,id:string,code:string,expires:number};
type Command = {id:string,action:string,state:string,time:number,result?:string};
type Refresh = (removed?:string)=>void;
type Action = "add"|"rename"|"invite"|"remove"|"reboot";

async function edit(action:Action, name:string, id?:string):Promise<Invite|Command|null> {
  const token=localStorage.getItem("seven-dg-token");
  const path=id?"/"+id+(action==="invite"?"/invite":action==="reboot"?"/reboot":""):"";
  const response=await fetch("/monitor/api/agents"+path,{
    method: action==="rename"?"PUT":action==="remove"?"DELETE":"POST",
    headers:{"Content-Type":"application/json",...(token?{Authorization:"Bearer "+token}:{})},
    body:action==="add"||action==="rename"?JSON.stringify({name:name.trim()}):
      action==="reboot"?JSON.stringify({confirmName:name}):undefined,
    cache:"no-store", redirect:"error",signal:AbortSignal.timeout(10000)
  });
  if(!response.ok) {
    const messages:Record<number,string>={400:"名称或确认信息不正确",401:"请重新登录 7DG",403:"需要管理员权限",404:"请刷新列表确认节点是否存在",409:"服务器离线、已有重启请求或节点当前不可重启",429:"两分钟内已有重启请求，请稍后再试"};
    throw Error(messages[response.status]||"操作失败，请检查监控服务");
  }
  if(response.status===204) return null;
  return response.json();
}

function CopyText({value,label}:{value:string,label:string}) {
  const [notice,setNotice]=useState("");
  useEffect(()=>{setNotice("");},[value]);
  const copy=async()=>{
    try {await navigator.clipboard.writeText(value); setNotice("已复制");}
    catch {setNotice("请手动复制");}
  };
  return <div className="copybox"><code>{value}</code>
    <button type="button" aria-label={"复制"+label} onClick={copy}>
      {notice==="已复制"?<Check size={16}/>:<Copy size={16}/>}{notice||"复制"}
    </button></div>;
}

function AgentDialog({host,close,refresh}:{
  host?:Host,close:()=>void,refresh:Refresh
}) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [name,setName]=useState(host?.name||"");
  const [os,setOs]=useState<keyof typeof commands>(host?.metrics?.os==="Windows"?"Windows":"Linux");
  const [invite,setInvite]=useState<Invite|null>(null);
  const [busy,setBusy]=useState(false);
  const [removing,setRemoving]=useState(false);
  const [rebootMode,setRebootMode]=useState(false);
  const [confirmName,setConfirmName]=useState("");
  const [rebootJob,setRebootJob]=useState<Command|null>(null);
  const [error,setError]=useState("");
  useEffect(()=>{
    const element=dialog.current!;
    element.showModal();
    return ()=>element.close();
  },[]);
  async function update(action:Action) {
    if(busy) return;
    setBusy(true); setError("");
    try {
      const result=await edit(action,action==="reboot"?confirmName:name,invite?.id||host?.id);
      refresh(action==="remove"?host?.id:undefined);
      if(action==="reboot" && result) setRebootJob(result as Command);
      else if(result) setInvite(result as Invite);
      else close();
    } catch(e) { setError(e instanceof Error && e.constructor===Error?e.message:"请求未完成，请刷新列表确认结果"); }
    finally { setBusy(false); }
  }
  function submit(e:FormEvent){
    e.preventDefault();
    if(!invite && !removing) void update(host?"rename":"add");
  }
  useEffect(()=>{
    if(!rebootJob || !host?.id || ["completed","failed","expired"].includes(rebootJob.state)) return;
    let live=true;
    const check=async()=>{
      try {
        const token=localStorage.getItem("seven-dg-token");
        const response=await fetch("/monitor/api/agents/"+host.id+"/command",{
          headers:token?{Authorization:"Bearer "+token}:{},cache:"no-store",redirect:"error",
          signal:AbortSignal.timeout(7000)
        });
        if(response.ok && live) setRebootJob(await response.json());
      } catch {}
    };
    const timer=setInterval(check,3000);
    return ()=>{live=false;clearInterval(timer);};
  },[host?.id,rebootJob?.id,rebootJob?.state]);
  return <dialog ref={dialog} aria-labelledby="agent-title" className="agent-dialog" onCancel={e=>{e.preventDefault();if(!busy) close();}}>
    <div className="row"><h2 id="agent-title">{invite?"安装探针":removing?"移除服务器":rebootMode?"重启服务器":host?"管理服务器":"添加服务器"}</h2>
      <button type="button" className="dismiss" aria-label="关闭" disabled={busy} onClick={close}><X size={19}/></button></div>
    {rebootJob ? <>
      <div className={"restart-state state-"+rebootJob.state}>
        <RotateCcw size={23} className={["queued","dispatched"].includes(rebootJob.state)?"restart-spin":""}/>
        <strong>{{queued:"等待探针接收",dispatched:"探针已接收重启指令",completed:"服务器已重新上线",failed:"探针执行重启失败",expired:"指令已过期"}[rebootJob.state]||"正在检查重启状态"}</strong>
      </div>
      <p>服务器「{host?.name}」的重启状态每 3 秒更新。此操作会暂时中断该服务器上的服务。</p>
      {rebootJob.state==="dispatched"&&<small>探针已收到指令，等待服务器重新上线。可能需要几分钟。</small>}
      {rebootJob.state==="failed"&&<small>请查看目标服务器上的探针日志及系统权限设置，然后重试。</small>}
      {rebootJob.state==="expired"&&<small>探针未能在 2 分钟内接收指令，请确认服务器在线后重新发起。</small>}
      <div className="row"><span/><button className="primary" onClick={close}>关闭</button></div>
    </> : rebootMode ? <>
      <p className="warning"><TriangleAlert size={17}/>重启会立即中断该服务器上的所有服务。请确认当前没有重要任务正在运行。</p>
      <label>输入服务器名称确认<input autoFocus value={confirmName} onChange={e=>setConfirmName(e.target.value)} placeholder={host?.name}/></label>
      <div className="row"><button className="quiet" onClick={()=>setRebootMode(false)}>取消</button>
        <button className="danger reboot-action" disabled={busy||confirmName!==host?.name} onClick={()=>void update("reboot")}>
          <RotateCcw size={16}/>确认并重启
        </button></div>
    </> : removing ? <>
      <p>移除「{host?.name}」后将立即停止接收该节点的数据，历史曲线也将从面板移除。远端探针需在对应机器上单独卸载。</p>
      <div className="row"><button className="quiet" onClick={()=>setRemoving(false)}>取消</button>
        <button disabled={busy} className="danger" onClick={()=>update("remove")}>确认移除</button></div>
    </> : invite ? <>
      <p>在「{invite.name}」上安装探针。每台服务器使用自己的配对码。</p>
      {location.origin!=="https://"+__FSWL_DOMAIN__ && <p className="warning">当前地址与配置的主面板不一致。请在正式站点生成配对码。</p>}
      <div className="ranges">{(["Linux","Windows"] as const).map(key=>
        <button key={key} aria-pressed={os===key} onClick={()=>setOs(key)}>{key==="Linux"?<Server size={16}/>:<Monitor size={16}/>}{key}</button>)}</div>
      <h3>1　{os==="Linux"?"在 root 终端执行":"以管理员身份运行 PowerShell"}</h3>
      <small>{os==="Linux"?"需要 Python 3、curl、sudo 和 systemd，可用宝塔终端。":"适用于 Windows Server 2016+，需要 Windows PowerShell 5.1。"}</small>
      <CopyText value={commands[os]} label="安装命令"/>
      <h3>2　按提示粘贴一次性配对码</h3>
      <small>15 分钟内有效，{time(invite.expires)} 到期。输入时不会显示明文。</small>
      <CopyText value={invite.code} label="配对码"/>
      <div className="row"><button disabled={busy} className="quiet" onClick={()=>update("invite")}>重新生成配对码</button>
        <button className="primary" onClick={close}>返回列表</button></div>
    </> : <form onSubmit={submit}>
      <label>服务器名称<input required autoFocus maxLength={40} value={name} onChange={e=>setName(e.target.value)} placeholder="例如 新加坡 · 应用服务器"/></label>
      {host ? <>
        <button type="button" className="quiet install" disabled={busy} onClick={()=>update("invite")}>生成新配对码并查看安装步骤<ChevronRight size={17}/></button>
        <small>新码会替换未使用的配对码。新探针配对成功后，旧探针才会停止上报。</small>
        {host.canReboot && <>
          <button type="button" className="restart-action" disabled={busy||!active(host)}
            onClick={()=>{setConfirmName("");setRebootMode(true);setError("");}}>
            <RotateCcw size={17}/>重启服务器
          </button>
          <small>{active(host)?"仅在线探针支持重启。请确认主机当前没有重要任务。":"服务器离线或尚未接入，无法重启。"}</small>
        </>}
      </> : <p>下一步可选择 Linux 或 Windows 安装命令。探针通过 HTTPS 上报指标，并能接收管理员确认的重启请求。无需填写服务器密码。</p>}
      <div className="row">
        {host?<button className="erase" disabled={busy} type="button" onClick={()=>{setError("");setRemoving(true);}}><Trash2 size={16}/>移除</button>:
          <button type="button" className="quiet" onClick={close}>取消</button>}
        <button className="primary" disabled={busy||!name.trim()||name.trim()===host?.name}>{host?"保存名称":"生成配对码"}</button>
      </div>
    </form>}
    {error && <p role="alert" className="warning">{error}</p>}
  </dialog>;
}

function Readout({host:h}:{host:Host}) {
  const m=h.metrics;
  if(!active(h)||!m) return <span className="inactive">{h.state==="待接入"?"等待探针配对":h.time?"上次上报 "+new Date(h.time).toLocaleString("zh-CN"):"暂无实时数据"}</span>;
  const values=[["CPU",m.cpu],["内存",m.memory/m.memoryTotal*100],["磁盘",m.disk/m.diskTotal*100]] as const;
  return <span className="readings">{values.map(([label,v])=><span key={label}>{label} <b>{+v.toFixed(1)}%</b><span className="meter"><i style={{width:v+"%",background:v>=90?"var(--orange)":undefined}}/></span></span>)}</span>;
}

export function Nodes({data,choose,refresh}:{data:Snapshot,choose:(id:string)=>void,refresh:Refresh}) {
  const [editing,setEditing]=useState<Host|"new"|null>(null);
  return <section className="fleet">
    <div className="row"><h2>服务器列表</h2><button className="primary" onClick={()=>setEditing("new")}><Plus size={17}/>添加服务器</button></div>
    <div className="nodes">{data.hosts.map(h=><article className="card machine" key={h.id}>
      <button className="node" onClick={()=>choose(h.id)}>
        <span className="machine-name"><span className="server-icon">{h.metrics?.os==="Windows"?<Monitor size={22}/>:<Server size={22}/>}</span>
          <span><strong>{h.name}</strong><small>{h.metrics?h.metrics.os+" · "+h.metrics.cores+" 核 · "+bytes(h.metrics.memoryTotal):"未收到采样"}</small></span>
        </span>
        <Readout host={h}/>
        <span className="badge" data-state={h.state}><i/>{h.state==="正常"?"在线":h.state}</span><ChevronRight size={16}/>
      </button>
      {h.managed?<button className="manage" aria-label={"管理 "+h.name} onClick={()=>setEditing(h)}><Settings2 size={17}/>管理</button>:
        <small className="origin">{h.id==="local"?"主机":"配置文件"}</small>}
    </article>)}</div>
    {editing && <AgentDialog host={editing==="new"?undefined:editing} close={()=>setEditing(null)} refresh={refresh}/>}
  </section>;
}
