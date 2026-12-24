import { useEffect, useState } from "react";

export type Point = { time: number, cpu: number, memory: number, disk: number, rx: number|null, tx: number|null };
export type Host = {
  id: string, state: string, name: string, time: number, issues: string[], managed: boolean, canReboot: boolean,
  metrics: null | (Omit<Point,"time"> & { os: string, arch: string, cores: number, uptime: number, memoryTotal: number, diskTotal: number })
};
export type Snapshot = {
  hosts: Host[], selected: string, now: number, points: Point[],
  events: { time: number, name: string, warning: boolean, message: string }[]
};
export const time = (t: number, seconds = true) => new Date(t).toTimeString().slice(0, seconds ? 8 : 5);
export function duration(s: number) {
  return (s >= 86400 ? Math.floor(s/86400)+" 天 " : "") + (s >= 3600 ? Math.floor(s/3600)%24+" 小时 " : "") + Math.floor(s/60)%60+" 分钟";
}
export function bytes(n: number|null, rate = false) {
  if (n === null) return "—";
  const i = Math.max(0,Math.min(4,Math.floor(Math.log(n || 1)/Math.log(1024))));
  return +(n/1024**i).toFixed(i ? 2 : 0) + " " + ["B","KB","MB","GB","TB"][i] + (rate?"/s":"");
}
export const active = (h: Host) => h.state === "正常" || h.state === "告警";

export function useStatus(id: string, minutes: number, reset: (id:string)=>void) {
  const [data, setData] = useState<Snapshot>();
  const [error,setError] = useState("");
  const [version,refresh] = useState(0);
  const [busy,setBusy] = useState(false);
  useEffect(() => {
    let alive = true, pending = false;
    let controller: AbortController;
    async function poll(manual=false) {
      if (pending || document.hidden) return;
      pending = true;
      if (manual) setBusy(true);
      controller = new AbortController();
      const timeout = setTimeout(()=>controller.abort(),4500);
      try {
        const token = localStorage.getItem("seven-dg-token");
        const response = await fetch("/monitor/api/status?id="+encodeURIComponent(id)+"&minutes="+minutes, {
          headers: token ? {Authorization:"Bearer "+token} : {}, signal:controller.signal, cache:"no-store", redirect:"error"
        });
        if (!alive) return;
        if ([401,403].includes(response.status)) {
          setData(undefined);
          setError(response.status === 401 ? "请先登录 7DG 管理员账号" : "当前账号没有监控权限");
          return;
        }
        if (response.status===404 && id!=="local") { reset("local"); return; }
        if (!response.ok) throw Error();
        const result: Snapshot = await response.json();
        if (!result.hosts?.length) throw Error();
        if (alive) { setData(result); setError(""); }
      } catch {
        if (alive) setError("监控连接中断，正在重试");
      } finally {
        clearTimeout(timeout);
        pending = false;
        if (alive) setBusy(false);
      }
    }
    const tick = () => void poll();
    const timer = setInterval(tick,5000);
    const session = (event: StorageEvent) => {
      if (!event.key || event.key === "seven-dg-token") { setData(undefined); refresh(v=>v+1); }
    };
    void poll(true);
    window.addEventListener("storage", session);
    document.addEventListener("visibilitychange",tick);
    return () => {
      alive = false;
      controller?.abort();
      clearInterval(timer);
      window.removeEventListener("storage",session);
      document.removeEventListener("visibilitychange",tick);
    };
  },[id,minutes,version,reset]);
  return {data,error,busy,reload:()=>refresh(v=>v+1)};
}
