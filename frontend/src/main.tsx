import { useState, useEffect, type CSSProperties } from "react";
import { createRoot } from "react-dom/client";
import { MotionConfig, motion } from "framer-motion";
import { Activity, LayoutDashboard, Bell, Server, ArrowUpRight, RefreshCw, Moon, Sun, Clock3,
  Cpu, MemoryStick, HardDrive, ArrowDownUp, CircleCheck, TriangleAlert, ChevronDown, ArrowLeft, Radio } from "lucide-react";
import { active, bytes, duration, time, useStatus, type Host, type Snapshot } from "./data";
import { Chart, Spark, fields } from "./Chart";
import { Nodes } from "./Nodes";
import "./style.css";
import "./nodes.css";

const tabs = [["监控总览",LayoutDashboard],["服务器",Server],["告警记录",Bell]] as const;
const ranges = [[15,"15 分钟"],[60,"1 小时"],[360,"6 小时"],[1440,"24 小时"]] as const;
const local = ["localhost","127.0.0.1"].includes(location.hostname);
const site = local && !__FSWL_DOMAIN__.endsWith(".invalid") ? "https://" + __FSWL_DOMAIN__ + "/" : "/";
const pct=(a:number,b:number)=>+(100*a/b).toFixed(1);

function Badge({host}:{host:Host}) {
  return <span className="badge" data-state={host.state}><i/>{host.state==="正常"?"在线":host.state}</span>;
}

function Landscape({hosts,error}:{hosts:Host[],error:string}) {
  const online=hosts.filter(active).length, alerts=hosts.filter(h=>h.state==="告警").length;
  const offline=hosts.filter(h=>h.state==="离线").length;
  const label = error?"监控连接中断":offline?offline+" 台服务器离线":alerts?alerts+" 台服务器触发告警":
    online===hosts.length?"所有服务器运行正常":"正在等待节点上报";
  return <section className="landscape">
    <div className="eyebrow" data-warn={!!(alerts||offline||error)}><Activity size={18} strokeWidth={2.4}/> {error?"上次快照":"实时监控"}</div>
    <h2>{label}</h2>
    <div className="totals">{[["服务器",hosts.length],["在线",online],["离线",offline],["告警",alerts]].map(([k,n])=>
      <div key={k}><strong>{n}</strong><span>{k}</span></div>)}</div>
  </section>;
}

function Overview({data,select,minutes,range}:{data:Snapshot,select:(id:string)=>void,minutes:number,range:(n:number)=>void}) {
  const h=data.hosts.find(host=>host.id===data.selected)!;
  const m=h.metrics;
  const metrics=m && [
    ["cpu",Cpu,"CPU 使用率",m.cpu,"%",m.cores+" 核 · "+m.arch],
    ["memory",MemoryStick,"内存使用率",pct(m.memory,m.memoryTotal),"%",bytes(m.memory)+" / "+bytes(m.memoryTotal)],
    ["disk",HardDrive,"磁盘使用率",pct(m.disk,m.diskTotal),"%",bytes(m.disk)+" / "+bytes(m.diskTotal)],
    ["rx",ArrowDownUp,"网络下载",...bytes(m.rx,true).split(" "),"上传  "+bytes(m.tx,true)]
  ] as const;
  return <>
    <section className="row hostbar">
      <div className="hosttitle"><Server size={21}/>
        <h2>{h.name}</h2>
        {data.hosts.length>1 && <label className="choose"><ChevronDown size={18}/><select aria-label="切换服务器" value={h.id} onChange={e=>select(e.target.value)}>
          {data.hosts.map(s=><option value={s.id} key={s.id}>{s.name}</option>)}
        </select></label>}
        <Badge host={h}/>
      </div>
      {m && <div className="uptime"><span>{m.os}</span><Clock3 size={15}/>{active(h)?"已运行 "+duration(m.uptime):"最后上报 "+new Date(h.time).toLocaleString("zh-CN")}</div>}
    </section>
    {h.issues.length>0 && <p className="warning"><TriangleAlert size={16}/>{h.issues.join("、")}使用率已达到 90%</p>}
    {metrics && active(h) ? <div className="metrics">
      {metrics.map(([field,Icon,label,value,unit,sub])=><article className="card metric" key={field} style={{"--tint":fields[field][1]} as CSSProperties}>
        <div className="metric-label"><span><Icon size={19}/></span>{label}</div>
        <div className="number"><strong>{value}</strong><small>{unit}</small></div>
        <span className="sub">{sub}</span>
        <Spark points={data.points} field={field} gap={Math.max(20000,minutes*60000/110)}/>
      </article>)}
    </div> : <div className="card empty">{h.state==="离线"?"节点离线，已暂停显示实时指标":h.state==="待接入"?"请在服务器页为这台机器安装探针":"等待首次采样"}</div>}
    <div className="row trend"><h2>性能趋势</h2>
      <div className="ranges">{ranges.map(([n,label])=><button key={n} aria-pressed={minutes===n} onClick={()=>range(n)}>
        {n===minutes && <motion.i layoutId="range" transition={{type:"spring",stiffness:470,damping:43}}/>}{label}
      </button>)}</div>
    </div>
    <div className="charts"><Chart {...data} minutes={minutes}/><Chart {...data} minutes={minutes} network/></div>
  </>;
}

function Events({data}:{data:Snapshot}) {
  const [all,setAll]=useState(true);
  const rows=data.events.filter(e=>all||e.warning);
  return <section className="card events">
    <div className="row"><h3>最近 24 小时</h3><div className="ranges">
      {["全部","仅告警"].map((s,i)=><button key={s} aria-pressed={all===(i===0)} onClick={()=>setAll(i===0)}>{s}</button>)}
    </div></div>
    <p>CPU、内存或磁盘使用率达到 90%，或超过 20 秒未收到上报时记录告警。</p>
    {rows.length ? rows.map((e,i)=><div key={i} className="event">
      {e.warning?<TriangleAlert size={19} color="var(--orange)"/>:<CircleCheck size={19} color="var(--green)"/>}
      <strong>{e.name}</strong><span>{e.message}</span><time>{new Date(e.time).toLocaleString("zh-CN",{hour12:false})}</time>
    </div>):<div className="empty">这段时间没有{all?"事件":"告警"}</div>}
  </section>;
}

function Board() {
  const [view,show]=useState(0);
  const [id,select]=useState("local");
  const [minutes,range]=useState(15);
  const [dark,toggle]=useState(()=>localStorage.getItem("monitor-theme")==="dark");
  const {data,error,busy,reload}=useStatus(id,minutes,select);
  useEffect(()=>{window.scrollTo(0,0);},[view]);
  return <div className="board" data-dark={dark}>
    <aside>
      <div className="brand"><img src="/monitor/mark.svg" alt=""/><div>FUTSU<small>付尚未来服务器监控</small></div></div>
      <nav>{tabs.map(([label,Icon],i)=><button key={label} onClick={()=>show(i)} aria-current={i===view?"page":undefined}>
        {i===view && <motion.i layoutId="nav" transition={{type:"spring",stiffness:470,damping:43}}/>}
        <Icon size={19}/>{label}
      </button>)}</nav>
      <a className="back" href={site}><ArrowLeft size={17}/>返回 7DG<ArrowUpRight size={15}/></a>
    </aside>
    <main>
      <header><div className="row wrap">
        <h1>{tabs[view][0]}</h1>
        <div className="actions">
          {data && <span className="sync"><Radio size={16}/>{error?"上次更新":"更新于"} {time(data.now)}</span>}
          <button aria-label="刷新数据" title="刷新数据 · 每 5 秒自动更新" disabled={busy} onClick={reload}><RefreshCw size={18} className={busy?"spin":""}/></button>
          <button aria-label={dark?"切换浅色":"切换深色"} onClick={()=>{localStorage.setItem("monitor-theme",dark?"light":"dark");toggle(!dark);}}>
            {dark?<Sun size={19}/>:<Moon size={19}/>}
          </button>
        </div>
      </div></header>
      <div className="wrap content">
        {!data ? <section className="card empty" role="status">
          <Activity size={34}/><h2>{error||"正在读取服务器状态"}</h2>
          {error && <a href={site}>{error.includes("账号")?"前往 7DG":"返回 7DG"} <ArrowUpRight size={16}/></a>}
        </section> : <>
          {error && <p role="alert" className="warning">{error}。下方为上一次成功获取的数据。</p>}
          {view!==2 && <Landscape hosts={data.hosts} error={error}/>}
          {view===0 && <Overview data={data} {...{minutes,range,select}}/>}
          {view===1 && <Nodes data={data} choose={key=>{select(key);show(0);}} refresh={removed=>{
            if(removed===id) select("local");
            reload();
          }}/>}
          {view===2 && <Events data={data}/>}
        </>}
        <footer className="source-links">
          <a href={__FSWL_SOURCE_URL__} target="_blank" rel="noopener noreferrer">项目源码<ArrowUpRight size={13}/></a>
          <a href="/monitor/LICENSE.txt" target="_blank" rel="noopener noreferrer">AGPL-3.0</a>
          <a href="/monitor/THIRD_PARTY_NOTICES.txt" target="_blank" rel="noopener noreferrer">第三方许可</a>
        </footer>
      </div>
    </main>
  </div>;
}

createRoot(document.getElementById("root")!).render(<MotionConfig reducedMotion="user"><Board/></MotionConfig>);
