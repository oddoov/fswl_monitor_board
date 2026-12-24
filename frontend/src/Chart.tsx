import { useId, useState } from "react";
import { bytes, time, type Point } from "./data";
type Key = Exclude<keyof Point, "time">;
export const fields = {
  cpu: ["CPU","var(--blue)"], memory:["内存","var(--purple)"], disk:["磁盘","var(--orange)"],
  rx:["下载","var(--green)"], tx:["上传","var(--blue)"]
};

type Position = [number, number];
function line(points: Position[]) {
  return points.reduce((d,[x,y],i) => {
    if (!i) return "M"+x+" "+y;
    const [a,b] = points[i-1], dx=(x-a)*.32;
    return d+" C"+(a+dx)+" "+b+" "+(x-dx)+" "+y+" "+x+" "+y;
  },"");
}

function Lines({points,keys,limit,start,end,gap,mini=false}:{
  points:Point[], keys:Key[],limit:number,start:number,end:number,gap:number,mini?:boolean
}) {
  const prefix=useId();
  const width=mini?110:520, height=mini?40:180;
  return <svg aria-hidden viewBox={`0 0 ${width} ${height}`} preserveAspectRatio="none">
    {keys.map(k=>{
      const color=fields[k][1], id=prefix+k;
      const groups:Position[][]=[];
      let prev=-Infinity;
      for(const p of points){
        const n=p[k];
        if(n===null) {prev=-Infinity;continue;}
        if(p.time-prev>gap) groups.push([]);
        groups.at(-1)!.push([width*(p.time-start)/Math.max(1,end-start),height*(1-n/limit)]);
        prev=p.time;
      }
      return <g key={k}>
        <defs><linearGradient id={id} x2="0" y2="100%">
          <stop stopColor={color} stopOpacity={mini?.28:.18}/><stop offset="1" stopColor={color} stopOpacity=".005"/>
        </linearGradient></defs>
        {groups.map((g,i)=>{
          const d=line(g), [x,y]=g.at(-1)!;
          return <g key={i}>
            <path fill={"url(#"+id+")"} d={d+" L"+x+" "+height+" H"+g[0][0]+" Z"}/>
            <path d={d} fill="none" vectorEffect="non-scaling-stroke" stroke={color} strokeWidth={mini?1.75:2.1} strokeLinejoin="round" strokeLinecap="round"/>
            {(!mini || g.length===1) && i===groups.length-1 && <circle cx={x} cy={y} r={mini?2:3.5} fill={color} stroke="var(--surface)" strokeWidth={1.5}/>}
          </g>;
        })}
      </g>;
    })}
  </svg>;
}

export function Spark({points,field,gap}:{points:Point[],field:Key,gap:number}) {
  const last = points.slice(-35);
  if(!last.length) return null;
  return <div className="spark"><Lines points={last} mini limit={Math.max(1,...last.map(p=>p[field]??0))*1.15}
    keys={[field]} start={last[0].time} end={last.at(-1)!.time} gap={gap}/></div>;
}

export function Chart({points,now,minutes,network=false}:{points:Point[],now:number,minutes:number,network?:boolean}) {
  const [hover,setHover]=useState<number|null>(null);
  const keys:Key[]=network?["rx","tx"]:["cpu","memory"];
  const max = Math.max(1,...points.flatMap(p=>keys.map(k=>p[k]??0)));
  const limit=network?2**Math.ceil(Math.log2(Math.max(4,max))):100;
  const span=minutes*60000, start=now-span;
  const focus=hover===null?null:points.reduce<Point|null>((best,p)=>{
    const target=start+hover*span;
    return !best||Math.abs(p.time-target)<Math.abs(best.time-target)?p:best;
  },null);
  const x=focus?(focus.time-start)/span*100:0;
  return <section className="card chart">
    <div className="row"><h3>{network?"网络速率":"资源使用率"}</h3>
      <div className="legend">{keys.map(k=><span key={k}><i style={{background:fields[k][1]}}/>{fields[k][0]}</span>)}</div>
    </div>
    <div className={"plot "+(network?"net":"")} onPointerMove={e=>{
      const box=e.currentTarget.getBoundingClientRect(); setHover((e.clientX-box.left)/box.width);
    }} onPointerLeave={()=>setHover(null)} onPointerCancel={()=>setHover(null)}>
      {[0,1,2,3,4].map(i=><div className="gridline" key={i} style={{bottom:i*25+"%"}}>
        <span>{network?bytes(limit*i/4,true):i*25+"%"}</span>
      </div>)}
      <Lines points={points} keys={keys} limit={limit} start={start} end={now} gap={Math.max(20000,span/110)}/>
      <div className="times">{[0,1,2,3,4].map(i=><span key={i}>{time(start+span*i/4,false)}</span>)}</div>
      {focus && <div className="cursor" style={{left:x+"%"}}>
        <div className={x>50?"tooltip before":"tooltip"}>
          <strong>{time(focus.time)}</strong>
          {keys.map(k=><div key={k}>{fields[k][0]}　{network?bytes(focus[k],true):focus[k]+"%"}</div>)}
        </div>
      </div>}
      {!points.length && <div className="no-points">该时段暂无采样</div>}
    </div>
  </section>;
}
