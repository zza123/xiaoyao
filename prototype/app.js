const $=s=>document.querySelector(s),modal=$('dialog'),themes=['mint','white','forest'],colors=['#54dbbc','#fff','#337465']
const esc=s=>String(s).replace(/[&<>"']/g,x=>`&#${x.charCodeAt(0)};`)
const btn=(label,action,cls='secondary')=>`<button type="button" class="${cls}" onclick="${action}">${label}</button>`
const options=(list,current)=>list.map((n,i)=>`<option value="${i}" ${i===current?'selected':''}>${esc(n)}</option>`).join('')
const field=(title,key,attrs='')=>`<label>${title}<input required name="${key}" ${attrs}></label>`
const quantity=(title,key,val=1)=>field(title,key,`type="number" min="0.01" max="999999" step="0.01" value="${val}"`)
let theme=0,tab=0,member=0,grid=false,dark=false,senior=false,timer
try{theme=Math.max(0,themes.indexOf(localStorage.getItem('xiaoyao.theme')))}catch{}
let people=['自己','妈妈'],meds=[],tasks=[],logs=[]
function add(name,unit,stock,dose,time,who=member){
 const mid=meds.push({name,unit,who,batches:[{amount:stock}],get stock(){return round(this.batches.reduce((n,b)=>n+(b.expiry&&b.expiry<today?0:b.amount),0))}})-1
 schedule(mid,dose,time)
}
function schedule(mid,dose,time){
 tasks.push({id:tasks.length,mid,dose,time,status:'待确认',start:today,cycle:0})
}
add('示例药品 A','片',12,1,'08:00')
schedule(0,1,'12:30')
add('示例药品 B','粒',3,1,'18:30')
add('示例药品 C','袋',8,1,'12:30',1)
tasks[0].status='已服用'
logs.push({id:0,time:'08:05',debit:1,kind:'已服用'})
tasks.slice(0,4).forEach(t=>t.start=dateAt(-6))
const mine=()=>tasks.filter(t=>meds[t.mid].who===member&&occurs(t,today)).sort((a,b)=>a.time.localeCompare(b.time))
const stockList=()=>meds.map((m,i)=>({...m,i})).filter(m=>m.who===member)
const pending=t=>['待确认','稍后提醒'].includes(t.status)
const round=x=>Math.round(x*100)/100
const drug=(m,detail)=>`<div class="drug"><span class="icon"><i class="pill"></i></span><div class="grow"><b>${esc(m.name)}</b><br><small>${detail}</small></div></div>`
function toast(msg){clearTimeout(timer);$('#toast').textContent=msg;$('#toast').hidden=false;timer=setTimeout(()=>$('#toast').hidden=true,2400)}
function sheet(title,content){
 modal.innerHTML=`<div class="row"><h2>${esc(title)}</h2>${btn('关闭','modal.close()','flat')}</div>`+content
 if(!modal.open)modal.showModal()
}
function form(title,html,save,label='保存'){
 sheet(title,`<form>${html}<button class="wide primary">${label}</button><p role="alert"></p></form>`)
 modal.querySelector('form').onsubmit=e=>{
  e.preventDefault()
  const error=save(Object.fromEntries(new FormData(e.target)))
  if(error){e.target.querySelector('[role=alert]').textContent=error;return}
  modal.close();render()
 }
}
function go(n){modal.close();tab=n;render();window.scrollTo(0,0)}
function render(){
 document.body.className=['a','b','c'][theme]+(dark?' dark':'')+(senior?' senior':'')
 $('#page').innerHTML=`<div class="row top"><b>小药助手</b>模拟 12:30 · 不发送通知</div>
 <div class="row"><h2>${['中午好','我的药箱','服药记录','我的'][tab]}</h2>${btn(esc(people[member])+' ▾','members()')}</div>`+[home,box,historyPage,settings][tab]()
 $('nav').innerHTML=['今日','药箱','记录','我的'].map((x,i)=>
 (i===2?'<button aria-label="添加" aria-haspopup="dialog" onclick="quick()"><strong>＋</strong></button>':'')+
 `<button ${tab===i?'class="active" aria-current="page"':''} onclick="go(${i})"><span class="navSymbol">${tab===i?solidIcon(i):icon(i)}</span>${x}</button>`).join('')
}
function home(){
 const list=mine(),done=list.filter(t=>t.status==='已服用').length
 const t=list.filter(pending).sort((a,b)=>(a.later||a.time).localeCompare(b.later||b.time))[0],m=t&&meds[t.mid]
 const low=stockList().filter(m=>m.stock<=3)
 const last=logs.slice().reverse().find(l=>!l.date&&l.kind==='已服用'&&!l.revoked&&meds[tasks[l.id].mid].who===member)
 return `<small>12 月 30 日 · 周三</small><div class="week">${[...'一二三四五六日'].map((x,j)=>`<span class="${j===2?'today':''}">${x}<b>${[28,29,30,31,1,2,3][j]}</b></span>`).join('')}</div>
 <div class="hero">${t?`<div class="row"><div><div class="tag">${t.status==='稍后提醒'?'稍后提醒 · 模拟':t.time>'12:30'?'下一次用药':'待确认'}</div><div class="time">${t.later||t.time}</div></div><div class="ring" style="--pct:${done/list.length*100}%">${done}/${list.length}</div></div>
 ${drug(m,`${t.dose} ${esc(m.unit)} · 余 ${m.stock} ${esc(m.unit)}${last?' · 上次记录 '+last.time:''}`)}
 <div class="actions">${btn('稍后 10 分钟',`later(${t.id})`)}${btn('确认服用',`take(${t.id})`,'primary')}</div>`:
 `<h2>${list.length?(done===list.length?'今日计划已完成':'今日暂无待确认项'):'还没有用药计划'}</h2>${btn(list.length?'查看记录':'添加药品',list.length?'go(2)':'newMed()','wide secondary')}`}</div>
 ${last?btn(`最近打卡 ${last.time} · ${esc(meds[tasks[last.id].mid].name)}　撤销`,`undo(${logs.indexOf(last)})`,'flat wide'):''}
 ${low.length?btn(`补药提醒 · ${esc(low[0].name)} 仅余 ${low[0].stock} ${esc(low[0].unit)}${low.length>1?' 等 '+low.length+' 种':''}　›`,'go(1)','notice'):''}
 <div class="row"><h3>今日计划</h3><small>已服用 ${done} / ${list.length}</small></div>
 ${list.map(t=>`<div class="line"><i class="dot ${t.status==='已服用'?'done':''}"></i>${t.time}<b class="grow">${esc(meds[t.mid].name)}</b>${pending(t)?btn(t.later?'延至 '+t.later:t.time>'12:30'?'待服用':'待确认',`detail(${t.id})`,'flat'): `<small>${t.status}</small>`}</div>`).join('')}`
}
function detail(id){
 const t=tasks[id],m=meds[t.mid]
 sheet('本次计划',drug(m,`${t.time} · ${t.dose} ${esc(m.unit)}`)+`<div class="stack">${btn('确认服用',`take(${id})`,'primary')}${btn('稍后 10 分钟',`later(${id})`)}${btn('补录实际时间',`manual(${id})`)}${['已跳过','不确定'].map(x=>btn(x,`mark(${id},'${x}')`)).join('')}</div>`)
}
function later(id){
 const t=tasks[id];if(!pending(t))return
 const [h,m]=(t.later||t.time>'12:30'&&t.time||'12:30').split(':').map(Number)
 const a=h*60+m+10
 if(a>=1440){sheet('已跨天','当前演示只支持当天提醒。');return}
 t.later=[Math.floor(a/60),a%60].map(x=>String(x).padStart(2,'0')).join(':')
 t.status='稍后提醒';modal.close();render();toast('模拟提醒已延至 '+t.later)
}
function manual(id){
 sheet('补录实际时间',`<form>${field('今天的实际时间','time','type="time" max="12:30" value="12:30"')}<button class="primary wide">保存记录</button></form>`)
 modal.querySelector('form').onsubmit=e=>{e.preventDefault();take(id,e.target.elements.time.value,true)}
}
function take(id,time='12:30',verified=false){
 const t=tasks[id],m=meds[t.mid]
 if(!pending(t))return
 if(!verified&&time<t.time){
 sheet('核对提前记录',`<p>计划 ${t.time}，模拟当前时间 ${time}。仅在确实已经服用时记录。</p>${btn('已服用，确认记录',`take(${id},'${time}',true)`,'wide primary')}`);return}
 if(m.stock<t.dose){
 sheet('库存不足',drug(m,`现有 ${m.stock}，本次记录 ${t.dose} ${esc(m.unit)}`)+`<p>稍后处理会保存服药记录，暂不扣减库存。</p>${btn('立即补充',`refill(${t.mid},${id},'${time}')`,'primary wide')}${btn('稍后处理',`mark(${id},'已服用','${time}',0)`,'secondary wide')}`);return}
 mark(id,'已服用',time,t.dose)
}
function mark(id,kind,time='12:30',debit=0){
 const t=tasks[id];if(!pending(t))return
 const m=meds[t.mid]
 t.status=kind;t.later=null
 logs.push({id,kind,time,debit,parts:consume(t.mid,debit)})
 modal.close();render();toast(kind==='已服用'&&!debit?'已记录，库存待核对':'已保存 · '+kind)
}
function undo(i){
 const l=logs[i];if(l.revoked)return
 const t=tasks[l.id],m=meds[t.mid]
 l.revoked=true
 for(const {b,used} of l.parts||[{b:m.batches[0],used:l.debit}])b.amount=round(b.amount+used)
 if(!l.date)t.status='待确认'
 render();toast('已撤销本次记录')
}
function box(){
 return `<div class="row">${btn('＋ 添加药品','newMed()','flat')}${btn(grid?'列表视图':'网格视图','grid=!grid;render()','flat')}</div>
 <div class="${grid?'grid':''}">${stockList().map(m=>`<div class="card">${drug(m,`剩余 ${m.stock} ${esc(m.unit)}`)}
 <p>${mine().filter(t=>t.mid===m.i).map(t=>`${t.time} × ${t.dose}`).join(' · ')}</p>
 <div class="row">${btn('补充',`refill(${m.i})`,'flat')}${btn('加计划',`newPlan(${m.i})`,'flat')}${btn('批次',`batches(${m.i})`,'flat')}</div></div>`).join('')}</div>`+btn('出行备药清单','trip()','wide secondary')
}
function refill(mid,id,time){
 const m=meds[mid]
 form('补充库存',drug(m,`当前 ${m.stock} ${esc(m.unit)}`)+quantity('增加数量','amount',10)+'<label>有效期（可选）<input type="date" name="expiry"></label>',f=>{
 if(id!==undefined&&f.expiry&&f.expiry<today)return '过期批次不可用'
 if(id!==undefined&&round(m.stock+Number(f.amount))<tasks[id].dose)return '补充后仍不足，请核对数量'
 m.batches.push({amount:Number(f.amount),expiry:f.expiry})
 if(id!==undefined)take(id,time,true)
 else toast('库存已更新')
 },id===undefined?'确认补充':'补充并保存服药记录')
}
const slot=()=>quantity('每次用量','dose')+field('每日时间','time','type="time" value="12:30"')
function newMed(){
 form('快速添加',`<p>仅演示，请勿输入真实医疗资料。</p>${field('药品名称','name','maxlength="30" placeholder="如 示例药品 D"')}<div class="grid">${field('单位','unit','maxlength="6" value="片"')}${field('现有总量','stock','type="number" min="0" max="999999" step="0.01" value="30"')}</div>`+slot(),f=>{
 if(!f.name.trim()||!f.unit.trim())return '请填写名称与单位'
 add(f.name.trim(),f.unit.trim(),Number(f.stock),Number(f.dose),f.time)
 tab=1;grid=false;toast('已添加到药箱和今日计划')
 })
}
function newPlan(mid){
 if(!stockList().length)return newMed()
 const list=stockList()
 form('增加用药计划',`<label>药品<select name="med">${options(list.map(m=>m.name+' · '+m.unit),list.findIndex(m=>m.i===mid))}</select></label>`+slot()+field('开始日期','start',`type="date" value="${today}" min="${today}" max="2027-12-31"`)+`<label>重复周期<select name="cycle">${options(cycles,0)}</select></label>`,f=>{
 const index=list[Number(f.med)].i
 if(tasks.some(t=>t.mid===index&&t.time===f.time))return '该药品在此时间已有计划'
 schedule(index,Number(f.dose),f.time);Object.assign(tasks.at(-1),{cycle:Number(f.cycle),start:f.start});viewed=f.start;tab=2;toast('已添加计划')
 })
}
function reconcile(i){
 const l=logs[i],t=tasks[l.id],m=meds[t.mid]
 if(l.revoked||l.debit||l.checked)return
 if(m.stock<t.dose){refill(t.mid);return}
 l.parts=consume(t.mid,t.dose);l.debit=t.dose;render();toast('已核对并扣减')
}
function historyPage(){
 if(viewed!==today)return otherDay()
 const rows=logs.map((l,i)=>({...l,i})).filter(l=>!l.date&&meds[tasks[l.id].mid].who===member).sort((a,b)=>b.time.localeCompare(a.time)||b.i-a.i)
 return daySelector()+`<h3>12 月 30 日 · ${esc(people[member])}</h3><p>模拟日期 · 共 ${rows.filter(l=>!l.revoked&&l.kind==='已服用').length} 次服用</p>`+rows.map(l=>{
 const t=tasks[l.id],m=meds[t.mid]
 return `<div class="card"><div class="row"><b>${l.time}　${l.revoked?'已撤销':l.kind}</b>${l.revoked?'':btn('撤销',`undo(${l.i})`,'flat')}</div>${drug(m,`计划 ${t.time} · ${t.dose} ${esc(m.unit)} · 扣减 ${l.revoked?0:l.debit}`)}
 ${l.kind==='已服用'&&!l.revoked&&!l.debit?btn('库存待核对 · '+(m.stock<t.dose?'先补充':'确认扣减'),`reconcile(${l.i})`,'secondary wide'):''}</div>`}).join('')+
 btn('补录计划','pick()','secondary wide')
}
function pick(){
 sheet('选择要补录的计划',`<div class="stack">${mine().filter(pending).map(t=>btn(`${t.time} · ${esc(meds[t.mid].name)}`,`manual(${t.id})`)).join('')||'暂无待确认计划'}</div>`)
}
function members(){
 sheet('切换成员',`<div class="stack">${people.map((x,i)=>btn(esc(x)+(member===i?' ✓':''),`member=${i};go(${tab})`,member===i?'primary':'secondary')).join('')}${btn('＋ 添加成员','newMember()')}</div>`)
}
function newMember(){
 form('添加成员',field('昵称','nickname','maxlength="12"'),f=>{
 const n=f.nickname.trim()
 if(!n||people.includes(n))return '请输入不重复的昵称'
 member=people.push(n)-1;tab=0
 })
}
function quick(){
 sheet('快速操作',`<p>当前成员 · ${esc(people[member])}</p><div class="grid stack">${btn('添加药品','newMed()')}${btn('增加计划','newPlan()')}${btn('补录记录','pick()')}${btn('补充库存','chooseStock()')}</div>`)
}
function chooseStock(){
 sheet('选择药品',`<div class="stack">${stockList().map(m=>btn(esc(m.name),`refill(${m.i})`)).join('')||btn('添加药品','newMed()')}</div>`)
}
function chooseTheme(i){
 theme=i;render()
 try{localStorage.setItem('xiaoyao.theme',themes[i])}catch{toast('本次切换有效，浏览器无法保存偏好')}
}
function setup(){
 sheet('提醒保障中心',`<p>首次配置演示 · 选择设备查看步骤。原型不会申请权限，也无法检查手机配置。</p><div class="stack">${btn('Android 手机',"guide('Android',0)",'primary')}${btn('iPhone',"guide('iPhone',0)")}${btn('稍后设置','modal.close()','flat')}</div>`)
}
function guide(platform,i){
 const steps=[['通知与声音','在系统通知设置中允许小药助手发送通知，并确认声音和锁屏显示符合你的隐私偏好。'],
 ...(platform==='Android'?[['闹钟与提醒','在系统特殊应用权限里检查闹钟和提醒。没有精确提醒权限时，提醒可能延迟。'],['后台与省电','检查电池限制和自启动设置。不同厂商的设置入口不同，强制停止后请重新打开应用。']]:[['专注模式','核对正在使用的专注模式是否允许本应用的通知。静音时普通通知可能没有声音。'],['免费签名','使用免费个人签名时，请在独立日历设置到期前提醒，并提前导出备份。']]),
 ['锁屏测试','正式版需要锁屏后核对真实通知。这里仅预览文案，不代表设备已配置成功。']]
 sheet(platform+' · '+(i+1)+' / 4',`<progress style="width:100%;accent-color:var(--brand)" value="${i+1}" max="4"></progress><h3>${steps[i][0]}</h3><p>${steps[i][1]}</p><div class="actions" style="margin-top:20px">${btn('上一步',i?`guide('${platform}',${i-1})`:'setup()')}${btn(i===3?'预览提醒':'下一步',i===3?'demo()':`guide('${platform}',${i+1})`,'primary')}</div>`)
}
function demo(){
 sheet('模拟通知',`<h3>小药助手　12:30</h3><p>请核对今日用药计划。此处仅演示通知内容。</p>${btn('查看今日','go(0)','primary wide')}`)
}
function settings(){
 return `<h3>外观主题</h3><div id="tabs">${themes.map((x,i)=>`<button style="--swatch:${colors[i]}" onclick="chooseTheme(${i})" aria-pressed="${theme===i}">${names[i+1]}</button>`).join('')}</div>
 <div class="stack">${btn('深色模式　'+(dark?'已开启':'已关闭'),'dark=!dark;render()')}${btn('长辈大字　'+(senior?'已开启':'已关闭'),'senior=!senior;render()')}${btn('家庭成员管理','members()')}${btn('提醒保障中心 · 模拟','setup()')}</div>
 <div class="card"><b>关于交互原型</b><p>仅主题保存在此浏览器。成员、打卡、库存和外观开关随刷新重置。当前为单日模拟，无真实提醒。</p></div>`
}
render()
try{
 if(!localStorage.getItem('xiaoyao.guideSeen')){
  setup()
  localStorage.setItem('xiaoyao.guideSeen','1')
 }
}catch{setup()}
