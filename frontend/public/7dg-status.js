// Standalone integration for existing 7DG builds. Only the overview mounts a poller.
(() => {
  if (customElements.get("fswl-status")) return;
  function admin() {
    try {
      return JSON.parse(localStorage.getItem("seven-dg-profile"))?.role === "ADMIN"
        && !!localStorage.getItem("seven-dg-token");
    } catch { return false; }
  }

  class ServerStatus extends HTMLElement {
    connectedCallback() {
      if (!this.shadowRoot) this.attachShadow({mode:"open"});
      this.shadowRoot.innerHTML = `
        <style>
          :host{display:block;min-width:0}
          a{display:flex;flex-wrap:wrap;gap:14px;align-items:center;background:var(--ui-surface,#fff);
            border-radius:var(--ui-radius,12px);border:1px solid var(--ui-border,#e3e6ed);padding:16px 20px;
            color:var(--ui-text,#18202d);text-decoration:none;font-size:14px;font-variant-numeric:tabular-nums}
          a:hover{border-color:var(--ui-primary,#0868df)}
          a:active{opacity:.76}
          b{display:flex;gap:9px;align-items:center;font-weight:600}
          svg,em{color:var(--ui-primary,#0868df)}
          span{color:var(--ui-muted,#606b7d);font-size:13px;white-space:pre-wrap;overflow-wrap:anywhere}
          em{font-style:normal;font-weight:550;margin-left:auto;font-size:13px}
          strong{font-size:13px;color:var(--ui-muted,#606b7d)}
          strong[data-state="正常"]{color:#00795b}
          strong[data-state="离线"],strong[data-state="告警"]{color:#ad500a}
          @media(max-width:670px){a{padding:14px;gap:10px}span{order:1;width:100%}}
        </style>
        <a href="/monitor/"><b><svg width="19" height="19" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
          <rect x="3" y="3" width="18" height="7" rx="2"/><rect x="3" y="14" width="18" height="7" rx="2"/>
          <path d="M6 6.5h2M6 17.5h2"/></svg>服务器状态</b><strong>连接中</strong><span></span><em>查看监控 ↗</em></a>`;
      this.poll = async () => {
        if (document.hidden || this.busy || !this.isConnected) return;
        if (!admin()) return this.remove();
        this.busy = true;
        const status = this.shadowRoot.querySelector("strong");
        const detail = this.shadowRoot.querySelector("span");
        const request = new AbortController();
        this.request = request;
        const timer = setTimeout(() => request.abort(), 5000);
        try {
          const response = await fetch("/monitor/api/summary", {
            headers:{ Authorization:"Bearer "+localStorage.getItem("seven-dg-token") },
            signal:request.signal, cache:"no-store", redirect:"error"
          });
          if (!response.ok) throw Error();
          const {state,cpu,memory,disk,issues,hosts=[]} = await response.json();
          if (!admin() || !this.isConnected) return;
          status.dataset.state = status.textContent = state;
          detail.textContent = cpu == null ? "暂时没有实时数据" :
            "CPU "+cpu+"%　 内存 "+memory+"%　 磁盘 "+disk+"%"+(issues.length?"　 "+issues.join("、")+"偏高":"");
          if (hosts.length > 1) {
            const online = hosts.filter(h=>["正常","告警"].includes(h.state)).length;
            const attention = hosts.filter(h=>["离线","告警"].includes(h.state));
            status.dataset.state = attention.length ? "告警" : online===hosts.length ? "正常" : "等待";
            status.textContent = online+"/"+hosts.length+" 在线";
            detail.textContent = "主机 "+detail.textContent+(attention.length?"　 "+attention.map(h=>h.name+" "+h.state).join("、"):"");
          }
        } catch {
          status.dataset.state = status.textContent = "暂不可用";
          detail.textContent = "";
        } finally {
          clearTimeout(timer);
          this.busy = false;
        }
      };
      this.poll();
      this.timer = setInterval(this.poll, 15000);
      document.addEventListener("visibilitychange",this.poll);
    }
    disconnectedCallback() {
      clearInterval(this.timer);
      this.request?.abort();
      document.removeEventListener("visibilitychange",this.poll);
    }
  }
  customElements.define("fswl-status",ServerStatus);
  function mount() {
    const strip = document.querySelector(".dashboard-page > .metric-strip");
    if (!strip) return;
    const current = strip.parentElement.querySelector("fswl-status");
    if (!admin()) current?.remove();
    else if (!current) strip.after(document.createElement("fswl-status"));
  }
  const root = document.getElementById("root");
  if (root) {
    new MutationObserver(mount).observe(root,{childList:true,subtree:true});
    window.addEventListener("storage",mount);
    mount();
  }
})();
