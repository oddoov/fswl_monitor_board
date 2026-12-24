// Run after deploy/build.sh. Optionally set FSWL_7DG_DIST to a built 7DG frontend.
const {createHash}=require('node:crypto');
const {chromium} = require('playwright');
const assert = require('node:assert/strict');
const http = require('node:http');
const fs = require('node:fs');
const os = require('node:os');
const {spawn,execFile}=require('node:child_process');
const runFile=require('node:util').promisify(execFile);
const {setTimeout:delay}=require('node:timers/promises');

(async()=>{
  const auth = http.createServer((req,res)=>{
    res.setHeader('Content-Type','application/json');
    assert.equal(req.url,'/api/auth/permissions');
    const role = req.headers.authorization === 'Bearer demo' ? 'ADMIN' : 'STUDENT';
    res.end(JSON.stringify({role}));
  });
  await new Promise(ok=>auth.listen(0,'127.0.0.1',ok));
  const port=18797;
  const dir=fs.mkdtempSync(os.tmpdir()+'/fswl-check-');
  const key='a'.repeat(40);
  const server=spawn(process.env.JAVA_HOME ? process.env.JAVA_HOME+'/bin/java' : 'java',
    ['-jar','backend/target/fswl-monitor.jar','--server.port='+port,'--monitor.data='+dir,
      '--monitor.name=香港主机','--monitor.auth-base=http://127.0.0.1:'+auth.address().port,'--monitor.agents=remote:测试节点:'+key],
    {stdio:'inherit'});
  let browser;
  try{
    const base='http://127.0.0.1:'+port;
    for(let i=0;i<60;i++){
      try{if((await fetch(base+'/monitor/')).ok) break;}catch{}
      await delay(250);
    }
    await delay(1400);
    const call=(path,token,body,method=body?'POST':'GET')=>fetch(base+'/monitor/api/'+path,{
      headers:{...(token?{Authorization:'Bearer '+token}:{}),'Content-Type':'application/json'},
      method,body:body===undefined?undefined:JSON.stringify(body)
    });
    assert.equal((await call('summary')).status,401);
    assert.equal((await call('status','student')).status,403);
    assert.equal((await call('agents','student',{name:'test'})).status,403);
    assert.equal((await call('agents',null,{name:'test'})).status,401);
    const hashes={};
    for(const doc of ['LICENSE.txt','THIRD_PARTY_NOTICES.txt']){
      const response=await fetch(base+'/monitor/'+doc);
      assert.equal(response.status,200);
      assert.equal(await response.text(),fs.readFileSync(doc==='LICENSE.txt'?'LICENSE':doc,'utf8'));
    }
    for(const ext of ['py','ps1']){
      const file='fswl-agent.'+ext;
      const source=await (await fetch(base+'/monitor/'+file)).text();
      assert.equal(source,fs.readFileSync('frontend/dist/'+file,'utf8'));
      assert(source.includes('https://'+fs.readFileSync('frontend/dist/site.domain','utf8').trim()+'/monitor/api/'));
      hashes[ext]=createHash('sha256').update(source).digest('hex');
    }
    assert.equal((await call('status?minutes=2','demo')).status,400);
    const data=await (await call('status','demo')).json();
    assert(data.hosts[0].metrics);
    assert.equal(data.hosts[0].name,'香港主机');
    const metrics=data.hosts[0].metrics;
    assert.equal((await call('report/remote','invalid',metrics)).status,403);
    assert.equal((await call('report/remote',key,{...metrics,cpu:120})).status,400);
    assert.equal((await call('report/remote',key,metrics)).status,204);
    assert.equal((await call('report/remote',key,metrics)).status,429);
    assert.equal((await (await call('status?id=remote','demo')).json()).points.length,1);
    const linux=await (await call('agents','demo',{name:'上海 · 测试节点'})).json();
    await runFile('python3',['-B','deploy/linux_integration.py',String(port)],{
      env:{...process.env,FSWL_TEST_CODE:linux.code}
    });
    const readback=await (await call('status?id='+linux.id,'demo')).json();
    assert.equal(readback.hosts.find(h=>h.id===linux.id).metrics.cpu,35);
    console.log('Access and agent OK');
    const chrome='/Applications/Google Chrome.app/Contents/MacOS/Google Chrome';
    const executablePath=process.env.CHROME_BIN || (fs.existsSync(chrome)?chrome:undefined);
    browser=await chromium.launch({executablePath,headless:true});
    for(const role of ['ADMIN','STUDENT']){
      const p=await browser.newPage({viewport:{width:1400,height:920}});
      const errors=[];
      p.on('pageerror',e=>errors.push(e.message));
      p.setDefaultTimeout(12000);
      await p.route('**/*',async route=>{
        const url=new URL(route.request().url());
        if(url.origin!==base) return route.abort();
        const path=url.pathname;
        if(path.startsWith('/monitor/'))return route.continue();
        if(path.startsWith('/api/')){
          const json=path.endsWith('/permissions')?{role}:path.endsWith('/site-content')?
            {brandNameEn:'FUTSU',brandNameZh:'付尚未来',dashboardTitle:'付尚未来成绩中台'}:[];
          return route.fulfill({json});
        }
        if(process.env.FSWL_7DG_DIST) return route.fulfill({path:process.env.FSWL_7DG_DIST+(path==='/'?'/index.html':path)});
        if(path!=='/')return route.fulfill({status:404,body:''});
        return route.fulfill({contentType:'text/html',body:`<!doctype html><html lang="zh-CN"><meta charset="utf-8">
          <div id="root"><div class="dashboard-page"><div class="metric-strip">7DG 测试总览</div></div></div>
          <script defer src="/monitor/7dg-status.js"></script></html>`});
      });
      await p.addInitScript(role=>{
        localStorage.setItem('seven-dg-profile',JSON.stringify({role,displayName:'测试管理员'}));
        localStorage.setItem('seven-dg-token',role==='ADMIN'?'demo':'student');
      },role);
      await p.goto(base+'/');
      await p.waitForSelector('.metric-strip');
      await p.waitForTimeout(800);
      if(role==='ADMIN'){
        await p.locator('fswl-status').getByText(/CPU/).waitFor();
        await p.screenshot({path:'/tmp/fswl-7dg.png',fullPage:true});
        await p.locator('fswl-status a').click();
        await p.waitForSelector('.metric');
        assert.match(await p.getByRole('link',{name:'项目源码'}).getAttribute('href'),/^https:\/\//);
        await p.locator('select').selectOption('remote');
        await p.locator('h2').getByText('测试节点').or(p.getByRole('heading',{name:'测试节点'})).first().waitFor();
        await p.getByRole('button',{name:'服务器',exact:true}).click();
        await p.getByText('添加服务器').click();
        await p.getByLabel('服务器名称').fill('新加坡 · 应用服务器');
        await p.getByText('生成配对码',{exact:true}).click();
        await p.getByText('Windows',{exact:true}).click();
        assert((await p.locator('dialog code').first().innerText()).includes(hashes.ps1));
        await p.getByText('Linux',{exact:true}).click();
        assert((await p.locator('dialog code').first().innerText()).includes(hashes.py));
        const code=await p.locator('dialog code').last().innerText();
        await p.getByText('返回列表').click();
        await p.getByText('待接入',{exact:true}).waitFor();
        const reply=await call('pair',code,{});
        assert.equal(reply.status,200);
        const fresh=await reply.json();
        assert.equal((await call('pair',code,{})).status,403);
        assert.equal((await call('report/remote',fresh.key,metrics)).status,403);
        assert.equal((await call('control/'+fresh.id+'/command','demo')).status,403);
        const path='report/'+fresh.id;
        assert.equal((await call(path,fresh.key,{...metrics,os:'Windows',cpu:27.5})).status,204);
        await p.getByRole('button',{name:'刷新数据'}).click();
        await p.getByText('27.5%',{exact:true}).last().waitFor();
        const state=await (await call('summary','demo')).text();
        assert(!state.includes(fresh.key)&&!state.includes(code));
        assert.equal(JSON.parse(state).hosts.length,4);
        assert.equal((await call('agents/'+fresh.id+'/reboot','student',{confirmName:'新加坡 · 应用服务器'})).status,403);
        assert.equal((await call('agents/'+fresh.id+'/reboot','demo',{confirmName:'新加坡'})).status,400);
        for (const width of [1380,390,320]) {
          await p.setViewportSize({width,height:860});
          await p.waitForTimeout(160);
          assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
          if(width!==320)await p.screenshot({path:'/tmp/fswl-nodes-'+width+'.png'});
        }
        await p.setViewportSize({width:1380,height:860});
        await p.getByRole('button',{name:'管理 新加坡 · 应用服务器'}).click();
        await p.getByLabel('服务器名称').fill('新加坡');
        await p.getByText('保存名称').click();
        await p.getByRole('button',{name:'管理 新加坡',exact:true}).click();
        await p.getByText('重启服务器',{exact:true}).click();
        await p.screenshot({path:'/tmp/fswl-restart-confirm.png'});
        const rebootButton=p.getByRole('button',{name:'确认并重启'});
        await p.getByLabel('输入服务器名称确认').fill('新加坡错字');
        assert.equal(await rebootButton.isDisabled(),true);
        await p.setViewportSize({width:390,height:844});
        await p.getByLabel('输入服务器名称确认').fill('新加坡');
        await p.screenshot({path:'/tmp/fswl-restart-confirm-mobile.png'});
        await rebootButton.click();
        await p.getByText('等待探针接收').waitFor();
        assert.equal(JSON.parse(await (await call('agents/'+fresh.id+'/command','demo')).text()).state,'queued');
        const command=(await call('control/'+fresh.id+'/command',fresh.controlKey));
        assert.equal(command.status,200);
        const reboot=await command.json();
        assert.equal(reboot.action,'reboot');
        assert.equal((await call('control/'+fresh.id+'/command',fresh.controlKey)).status,204);
        assert.equal((await call(path,fresh.controlKey,metrics)).status,403);
        assert.equal((await call('agents/'+fresh.id+'/reboot','demo',{confirmName:'新加坡'})).status,429);
        assert.equal((await call('control/'+fresh.id+'/command/'+reboot.id+'/complete',fresh.controlKey,{result:'completed'})).status,204);
        await p.getByText('服务器已重新上线').waitFor();
        assert.equal((await call('agents/'+fresh.id+'/reboot','demo',{confirmName:'新加坡'})).status,429);
        await p.locator('dialog .row button.primary').click();
        await p.getByRole('button',{name:'管理 新加坡',exact:true}).click();
        await p.getByRole('button',{name:/移除$/}).click();
        await p.getByText('确认移除').click();
        await p.locator('dialog').waitFor({state:'detached'});
        assert.equal((await call(path,fresh.key,metrics)).status,403);
        assert.equal((await call('status?id='+fresh.id,'demo')).status,404);
        console.log('Agent browser flow OK');
      }else assert.equal(await p.locator('fswl-status').count(),0);
      assert.deepEqual(errors,[]);
      await p.close();
    }
    console.log('7DG OK');
  } finally {
    if(server.exitCode===null && server.signalCode===null){
      const ended=new Promise(ok=>server.once('exit',ok));
      server.kill();
      await ended;
    }
    fs.rmSync(dir,{recursive:true,force:true});
    auth.close();
    await browser?.close();
  }
})().catch(e=>{console.error(e);process.exitCode=1});
