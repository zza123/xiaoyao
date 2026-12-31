const today='2026-12-30'
let viewed=today
const dateAt=(n,base=today)=>new Date(Date.parse(base)+86400000*n).toISOString().slice(0,10)
const cycles=['每天','隔天','每周同一天','连续 7 天','服 7 天停 7 天','周一至周五','每月同日']
function occurs(t,date){
 const offset=(Date.parse(date)-Date.parse(t.start||today))/86400000
 const weekday=new Date(date).getUTCDay()
 return offset>=0&&[true,offset%2===0,offset%7===0,offset<7,offset%14<7,weekday>0&&weekday<6,date.slice(8)===(t.start||today).slice(8)][t.cycle||0]
}
function datesFor(mid,date){
 return tasks.filter(t=>t.mid===mid&&occurs(t,date))
}
function trip(){
 form('出行备药',field('出发','start',`type="date" value="${dateAt(1)}" min="${dateAt(1)}" max="2099-12-31"`)+field('返回（含当天）','end',`type="date" value="${dateAt(5)}" min="${dateAt(1)}" max="2099-12-31"`),f=>{
 const days=(Date.parse(f.end)-Date.parse(f.start))/86400000+1
 if(days<1||days>366)return '请选择 1 至 366 天的日期范围'
 const items=stockList().map(m=>{
 let need=0,missing=0
 const supply=available(m.i).map(b=>({...b}))
 for(let i=0;i<days;i++){
 const d=dateAt(i,f.start)
 let required=datesFor(m.i,d).reduce((s,t)=>s+t.dose,0)
 need+=required
 for(const b of supply){
 if(b.expiry&&b.expiry<d)continue
 const used=Math.min(required,b.amount)
 required-=used;b.amount-=used
 }
 missing+=required
 }
 return need?`<div class="line"><b class="grow">${esc(m.name)}</b>带 ${round(need)} ${esc(m.unit)}<small>${round(missing)>0?'缺 '+round(missing):'库存足够'}</small></div>`:''
 }).join('')
 setTimeout(()=>sheet('备药清单 · '+days+' 天',`<p>${f.start} 至 ${f.end} · ${esc(people[member])}</p>${items||'没有计划'}<p>按当前库存和有效期估算，未扣除出发前可能消耗的数量。清单不会改变库存。</p>`),0)
 },'生成清单')
}
function available(mid){
 return meds[mid].batches.filter(b=>!b.expiry||b.expiry>=today).slice().sort((a,b)=>(a.expiry||'9999').localeCompare(b.expiry||'9999'))
}
function consume(mid,qty){
 const parts=[]
 for(const b of available(mid)){
 const used=Math.min(b.amount,qty)
 if(used>0){b.amount=round(b.amount-used);qty=round(qty-used);parts.push({b,used})}
 }
 return parts
}
function batches(mid){
 const m=meds[mid]
 sheet(m.name,`<p>可用 ${m.stock} ${esc(m.unit)} · 优先扣减近期到期批次</p>`+m.batches.map((b,i)=>`<div class="line"><b>批次 ${i+1}</b>${b.amount} ${esc(m.unit)}<small>${b.expiry?b.expiry+(b.expiry<today?' 已过期':' 到期'):'未设有效期'}</small></div>`).join('')+btn('新批次入库',`refill(${mid})`,'wide primary'))
}
function daySelector(){
 return `<div class="row">${btn('前一天',"shiftDay(-1)",'flat')}<input aria-label="记录日期" style="width:155px" type="date" min="2026-12-01" max="2027-12-31" value="${viewed}" onchange="if(this.value&&this.validity.valid){viewed=this.value;render()}">${btn('后一天',"shiftDay(1)",'flat')}</div><div class="actions">${btn('今天',"viewed=today;render()",'flat')}${btn('用药报告','report()','flat')}</div>`
}
function shiftDay(n){
 const d=dateAt(n,viewed)
 if(d>='2026-12-01'&&d<='2027-12-31'){viewed=d;render()}
}
function report(){
 const rows=logs.filter(l=>meds[tasks[l.id].mid].who===member&&!l.revoked)
 const done=rows.filter(l=>l.kind==='已服用').length
 const plan=tasks.filter(t=>meds[t.mid].who===member)
 let total=0
 for(let i=-6;i<=0;i++) total+=plan.filter(t=>occurs(t,dateAt(i))).length
 const ratio=total?Math.round(done*100/total):0
 sheet('近 7 天 · '+people[member],`<p>${dateAt(-6)} 至 ${today}</p><h2>${total?ratio+'%':'暂无计划'}</h2><progress style="width:100%;accent-color:var(--brand)" max="100" value="${ratio}"></progress><p>按已确认服用次数计算，含今日尚未到点的计划。</p>`+
 [['计划总数',total],['已服用',done],['已跳过',rows.filter(l=>l.kind==='已跳过').length],['不确定',rows.filter(l=>l.kind==='不确定').length],['待确认或未核实',total-rows.length]].map(([title,n])=>`<div class="line">${title}<small>${n} 次</small></div>`).join('')+btn('导出记录 CSV','exportLog()','wide secondary'))
}
function exportLog(){
 const cell=v=>'"'+String(v).replace(/^[=+\-@\s]/,c=>"'"+c).replaceAll('"','""')+'"'
 const data=[['日期','成员','药品','计划','记录时间','状态','实际扣减','单位']]
 for(const l of logs){
 const t=tasks[l.id],m=meds[t.mid]
 if(m.who===member)data.push([l.date||today,people[member],m.name,t.time,l.time,l.revoked?'已撤销':l.kind,l.revoked?0:l.debit,m.unit])
 }
 const a=document.createElement('a')
 a.href=URL.createObjectURL(new Blob(['\ufeff'+data.map(r=>r.map(cell).join(',')).join('\r\n')],{type:'text/csv;charset=utf-8'}))
 a.download='小药助手-模拟记录.csv';a.click();setTimeout(()=>URL.revokeObjectURL(a.href),2000)
}
function otherDay(){
 return daySelector()+`<h3>${viewed<today?'历史计划':'未来计划'}</h3>`+(tasks.filter(t=>meds[t.mid].who===member&&occurs(t,viewed)).map(t=>{
 const m=meds[t.mid],i=logs.findIndex(l=>l.date===viewed&&l.id===t.id&&!l.revoked)
 return `<div class="card">${drug(m,`${t.time} · ${t.dose} ${esc(m.unit)}`)}${viewed>today?cycles[t.cycle||0]:i<0?`<p>自动漏服 · 未核实</p>${btn('补录',`backfill(${t.id})`,'wide secondary')}`:`<p>${logs[i].time} · 已服用</p>${btn('撤销',`undo(${i})`,'wide secondary')}`}</div>`
 }).join('')||'<p>该日没有计划</p>')
}
function backfill(id){
 const t=tasks[id],m=meds[t.mid]
 form('历史补录',`<p>${viewed} · ${esc(m.name)} · ${t.dose} ${esc(m.unit)}</p>`+field('实际时间','time',`type="time" value="${t.time}"`)+`<label>库存处理<select name="mode"><option value="skip">已校准，不重复扣减</option><option value="apply">从当前库存扣减</option></select></label>`,f=>{
 const debit=f.mode==='apply'?t.dose:0
 if(m.stock<debit)return '当前库存不足，请先核实库存'
 if(logs.some(l=>l.id===id&&l.date===viewed&&!l.revoked))return '已记录'
 logs.push({date:viewed,id,time:f.time,kind:'已服用',debit,parts:consume(t.mid,debit)})
 })
}
