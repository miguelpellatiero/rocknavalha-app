(function(){
if(top!==self){document.body.textContent="";return}
var sb=supabase.createClient(RN_CONFIG.url,RN_CONFIG.key,{auth:{storage:window.sessionStorage,flowType:"pkce"}}),V=document.getElementById("v"),gated=false,fid=null,T;
var installPrompt=null,installButton=document.getElementById("install-admin");
if("serviceWorker" in navigator){navigator.serviceWorker.register("./sw.js").catch(function(){})}
addEventListener("beforeinstallprompt",function(e){e.preventDefault();installPrompt=e;if(installButton)installButton.hidden=false});
addEventListener("appinstalled",function(){installPrompt=null;if(installButton)installButton.hidden=true});
if(installButton)installButton.onclick=function(){if(!installPrompt){msg("Android: menu > Instalar app. iPhone: Compartilhar > Adicionar à Tela de Início.");return}installPrompt.prompt();installPrompt.userChoice.then(function(){installPrompt=null;installButton.hidden=true})};
function $(i){return document.getElementById(i)}
function esc(t){return String(t).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function brl(c){return c==null?"":(c/100).toFixed(2).replace(".",",")}
function cents(s){s=s.trim();return s===""?null:Math.round(parseFloat(s.replace(",","."))*100)}
function msg(t){var m=$("toast");m.textContent=t;m.className="on";setTimeout(function(){m.className=""},2500)}
function view(id){["login","mfa","np","app"].forEach(function(x){$(x).hidden=x!==id})}
function out(){sb.auth.signOut().then(function(){location.reload()})}
// ver/ocultar senha
document.querySelectorAll(".eye").forEach(function(b){b.onclick=function(){var i=$(b.dataset.for),s=i.type==="password";i.type=s?"text":"password";b.textContent=s?"Ocultar":"Mostrar";b.setAttribute("aria-pressed",s);b.setAttribute("aria-label",s?"Ocultar senha":"Mostrar senha")}});
// login
$("g").onclick=function(){var b=$("g"),m=$("lm");b.disabled=true;m.textContent="Abrindo o Google...";sb.auth.signInWithOAuth({provider:"google",options:{redirectTo:location.origin+location.pathname}}).then(function(r){if(r.error){console.error("Falha ao iniciar OAuth Google no painel",r.error);b.disabled=false;m.textContent="Não foi possível abrir o Google: "+(r.error.message||"confira as URLs permitidas no Supabase e o provedor Google.")}}).catch(function(e){console.error("Falha ao iniciar OAuth Google no painel",e);b.disabled=false;m.textContent="Não foi possível iniciar o login Google. Confira a conexão e as URLs do OAuth."})};
$("lf").onsubmit=function(e){e.preventDefault();$("lm").textContent="";
  sb.auth.signInWithPassword({email:$("em").value.trim(),password:$("pw").value}).then(function(r){if(r.error){$("lm").textContent="E-mail ou senha incorretos.";return}$("pw").value=""})};
$("forgot").onclick=function(){var m=$("em").value.trim();if(!m){$("lm").textContent="Digite seu e-mail acima primeiro.";return}
  sb.auth.resetPasswordForEmail(m,{redirectTo:location.origin+location.pathname}).then(function(){$("lm").textContent="Se o e-mail estiver cadastrado, você receberá um link."})};
// porteiro: precisa estar logado + ser admin + ter passado pela verificação em duas etapas
function gate(){sb.auth.getSession().then(function(s){
  if(!s.data.session){gated=false;view("login");return}
  sb.rpc("am_i_admin").then(function(r){
    if(r.error||!r.data){sb.auth.signOut();view("login");$("lm").textContent="Esta conta não tem permissão de administrador.";return}
    sb.auth.mfa.getAuthenticatorAssuranceLevel().then(function(a){var l=a.data||{};
      if(l.currentLevel==="aal2")start();else if(l.nextLevel==="aal2")challenge();else enroll()})})})}
function challenge(){view("mfa");$("mfa-enroll").hidden=true;$("mm").textContent="";
  sb.auth.mfa.listFactors().then(function(l){var f=((l.data||{}).totp||[])[0];fid=f&&f.id;$("code").focus()})}
function enroll(){view("mfa");$("mm").textContent="";
  sb.auth.mfa.listFactors().then(function(l){return Promise.all((((l.data||{}).all)||[]).filter(function(f){return f.status==="unverified"}).map(function(f){return sb.auth.mfa.unenroll({factorId:f.id})}))})
  .then(function(){return sb.auth.mfa.enroll({factorType:"totp",friendlyName:"Painel"})}).then(function(r){
    if(r.error){$("mm").textContent="Não foi possível iniciar a verificação.";return}
    fid=r.data.id;$("qr").src=r.data.totp.qr_code;$("sec").textContent=r.data.totp.secret;$("mfa-enroll").hidden=false})}
$("mf").onsubmit=function(e){e.preventDefault();$("mm").textContent="";
  sb.auth.mfa.challengeAndVerify({factorId:fid,code:$("code").value.trim()}).then(function(r){
    if(r.error){$("mm").textContent="Código inválido. Tente de novo.";return}$("code").value="";gate()})};
// senha nova
$("nf").onsubmit=function(e){e.preventDefault();var p=$("np1").value;if(p.length<12){$("nm").textContent="Use pelo menos 12 caracteres.";return}
  sb.auth.updateUser({password:p}).then(function(r){if(r.error){$("nm").textContent="Não foi possível salvar. Tente outra senha.";return}$("np1").value="";msg("Senha alterada");gate()})};
$("nback").onclick=gate;$("chpw").onclick=function(){view("np")};$("out").onclick=out;
// sessão expira por inatividade (15 min); fecha a aba = sai
function idle(){clearTimeout(T);T=setTimeout(out,15*60*1000)}
["click","keydown","pointermove","touchstart"].forEach(function(ev){addEventListener(ev,function(){if(!$("app").hidden)idle()},{passive:true})});
function start(){history.replaceState(null,"",location.pathname);view("app");idle();show("agenda")}
sb.auth.onAuthStateChange(function(ev){
  if(ev==="PASSWORD_RECOVERY"){view("np");return}
  if(ev==="INITIAL_SESSION"||ev==="SIGNED_IN"){gated=true;setTimeout(gate,0)}
  if(ev==="SIGNED_OUT")gated=false});

// ===== painel =====
var TABS={
 servicos:{table:"services",order:"sort",add:1,cols:[["name","Servico","text"],["description","Descricao","text"],["price_cents","Preco (R$)","money"],["duration_min","Duracao (min)","int",40],["sort","Ordem","int",0],["active","Ativo","bool"]]},
 pacote:{table:"plans",order:"name",add:1,cols:[["name","Nome","text"],["price_cents","Preço (R$)","money"],["details","Detalhes","text"],["active","Ativo","bool"]]},
 barbeiros:{table:"barbers",order:"name",add:1,cols:[["name","Nome","text"],["active","Ativo","bool"]]},
 horarios:{table:"hours",order:"weekday",pk:"weekday",nodel:1,cols:[["weekday","Dia (0=dom ... 6=sáb)","ro"],["opens","Abre (vazio = fechado)","time"],["closes","Fecha","time"]]}};
function barberLinkForm(rows){var active=rows.filter(function(r){return r.id&&r.active}),box=document.createElement("section");box.className="card";box.innerHTML="<h2>Acesso do barbeiro</h2><p>O barbeiro precisa entrar uma vez no site com o e-mail que será vinculado.</p>";
 if(!active.length){box.insertAdjacentHTML("beforeend","<p>Cadastre e ative o barbeiro na lista abaixo antes de vincular uma conta.</p>");return box}
 var form=document.createElement("form");form.innerHTML="<label>Barbeiro <select name='barber'></select></label> <label>E-mail da conta <input name='email' type='email' autocomplete='off' required></label> <button type='submit'>Vincular conta</button><p role='status'></p>";
 var select=form.elements.barber;active.forEach(function(r){var option=document.createElement("option");option.value=r.id;option.textContent=r.name;select.appendChild(option)});
 form.onsubmit=function(e){e.preventDefault();var button=form.querySelector("button"),status=form.querySelector("[role=status]");button.disabled=true;sb.rpc("admin_assign_barber",{p_barber_id:select.value,p_email:form.elements.email.value.trim()}).then(function(r){button.disabled=false;if(r.error){status.textContent=r.error.message.indexOf("conta_nao_encontrada")>=0?"Essa conta ainda não existe no Supabase Auth. Peça ao barbeiro para entrar uma vez primeiro.":"Não foi possível vincular. Confira o e-mail e se ele já está associado a outro barbeiro.";return}status.textContent="Conta vinculada. O barbeiro já pode entrar em barbeiro.html.";form.reset()})};
 box.appendChild(form);return box}
function grid(t){var T=TABS[t],pk=T.pk||"id";sb.from(T.table).select("*").order(T.order).limit(100).then(function(r){
 if(r.error){V.textContent="Não foi possível carregar esta lista.";return}
 var rows=(r.data||[]).slice();if(T.add)rows.push({});
 var tb=document.createElement("table");tb.innerHTML="<tr>"+T.cols.map(function(c){return"<th>"+c[1]+"</th>"}).join("")+"<th></th></tr>";
 rows.forEach(function(row){var tr=document.createElement("tr"),ins=[],isNew=row[pk]===undefined;
  T.cols.forEach(function(c){var td=document.createElement("td"),i=document.createElement("input"),ty=c[2],v=row[c[0]];
   if(ty==="bool"){i.type="checkbox";i.checked=isNew?true:!!v}
   else if(ty==="time"){i.type="time";i.value=v?v.slice(0,5):""}
   else{i.value=ty==="money"?brl(v):(v==null?(isNew&&c[3]!=null?c[3]:""):v);if(ty==="ro")i.readOnly=true}
   td.appendChild(i);tr.appendChild(td);ins.push([c,i])});
  var td=document.createElement("td"),sv=document.createElement("button");sv.textContent=isNew?"Adicionar":"Salvar";
  sv.onclick=function(){var o={};ins.forEach(function(p){var ty=p[0][2],i=p[1];if(ty==="ro")return;
    o[p[0][0]]=ty==="bool"?i.checked:ty==="money"?cents(i.value):ty==="time"?(i.value||null):ty==="int"?(parseInt(i.value,10)||0):i.value.trim()});
   var q=isNew?sb.from(T.table).insert(o):sb.from(T.table).update(o).eq(pk,row[pk]);
   q.then(function(x){if(x.error)msg("Erro: "+x.error.message);else{msg("Salvo");grid(t)}})};
  td.appendChild(sv);
  if(!isNew&&!T.nodel){var d=document.createElement("button");d.textContent="Excluir";d.className="del";
   d.onclick=function(){if(confirm("Excluir este item?"))sb.from(T.table).delete().eq(pk,row[pk]).then(function(x){x.error?msg("Erro: "+x.error.message):grid(t)})};td.appendChild(d)}
  tr.appendChild(td);tb.appendChild(tr)});
 V.innerHTML="";if(t==="barbeiros")V.appendChild(barberLinkForm(rows));var w=document.createElement("div");w.className="sc";w.appendChild(tb);V.appendChild(w)})}
function agenda(){var now=new Date(),weekAgo=new Date(Date.now()-7*864e5).toISOString(),windowEnd=new Date(Date.now()+30*864e5).toISOString(),fields="id,service_name,starts_at,ends_at,name,phone,status,cancelled_at,barbers(name)";
 Promise.all([sb.from("appointments").select(fields).neq("status","cancelled").gte("starts_at",now.toISOString()).lte("starts_at",windowEnd).order("starts_at").limit(100),sb.from("appointments").select(fields).eq("status","cancelled").gte("cancelled_at",weekAgo).order("cancelled_at",{ascending:false}).limit(50)]).then(function(rs){
 if(rs[0].error||rs[1].error){V.textContent="Não foi possível carregar a agenda. Atualize a página ou verifique as permissões.";return}
 var rows=(rs[0].data||[]).concat(rs[1].data||[]).sort(function(a,b){return new Date(a.starts_at)-new Date(b.starts_at)});V.innerHTML=rows.length?"<p>Próximos 30 dias e cancelamentos dos últimos 7 dias (até 100 próximos e 50 cancelados).</p>":"<p>Nenhum agendamento para mostrar.</p>";
 rows.forEach(function(a){var d=document.createElement("div"),p=a.phone.replace(/\D/g,"");if(p.length<=11)p="55"+p;d.className="card";
  var o={timeZone:"America/Sao_Paulo",hour:"2-digit",minute:"2-digit"},dt=new Date(a.starts_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",weekday:"short",day:"2-digit",month:"2-digit",hour:"2-digit",minute:"2-digit"})+" - "+new Date(a.ends_at).toLocaleTimeString("pt-BR",o);
  d.innerHTML="<b>"+dt+"</b> · "+esc(a.service_name)+" · "+esc(a.barbers?a.barbers.name:"-")+"<br>"+esc(a.name)+" · <a href='https://wa.me/"+p+"' target='_blank' rel='noopener'>"+esc(a.phone)+"</a><br>Status: "+esc(a.status||"confirmed")+(a.status==="cancelled"&&a.cancelled_at?" · cancelado em "+new Date(a.cancelled_at).toLocaleDateString("pt-BR"):"")+" ";
  var sel=document.createElement("select");[["pending","Pendente"],["confirmed","Confirmado"],["in_progress","Em atendimento"],["cancelled","Cancelado"],["no_show","Ausente"]].forEach(function(x){var op=document.createElement("option");op.value=x[0];op.textContent=x[1];op.selected=x[0]===(a.status||"confirmed");sel.appendChild(op)});d.appendChild(sel);
  var b=document.createElement("button");b.textContent="Atualizar status";b.onclick=function(){b.disabled=true;sb.rpc("admin_set_appointment_status",{p_appointment:a.id,p_status:sel.value}).then(function(x){if(x.error){msg("Nao foi possivel atualizar.");b.disabled=false}else{msg("Status atualizado");agenda()}})};d.appendChild(b);V.appendChild(d)})})}
function reportMoney(c){return((Number(c)||0)/100).toLocaleString("pt-BR",{style:"currency",currency:"BRL"})}
function reportTable(id,headers,rows){var box=$(id);box.innerHTML="";if(!rows||!rows.length){box.textContent="Sem registros para este mes.";return}var wrap=document.createElement("div"),table=document.createElement("table"),head=document.createElement("tr");wrap.className="sc";headers.forEach(function(h){var th=document.createElement("th");th.textContent=h;head.appendChild(th)});table.appendChild(head);rows.forEach(function(row){var tr=document.createElement("tr");row.forEach(function(value){var td=document.createElement("td");td.textContent=value==null?"?":String(value);tr.appendChild(td)});table.appendChild(tr)});wrap.appendChild(table);box.appendChild(wrap)}
function relatorios(){function status(text){$("report-status").textContent=text||""}var now=new Date(),parts=new Intl.DateTimeFormat("en-US",{timeZone:"America/Sao_Paulo",year:"numeric",month:"2-digit"}).formatToParts(now),year=parts.find(function(x){return x.type==="year"}).value,month=parts.find(function(x){return x.type==="month"}).value,monthValue=year+"-"+month;V.innerHTML="<section class='card report-controls'><h2>Dashboard mensal</h2><p>Resumo de cortes concluidos, valores recebidos, barbeiros, servicos e formas de pagamento.</p><label>Mes do relatorio <input id='report-month' type='month' value='"+monthValue+"' max='"+monthValue+"'></label> <button id='report-load' type='button'>Atualizar</button> <button id='report-save' class='primary' type='button'>Salvar relatorio deste mes</button><p id='report-status' role='status' aria-live='polite'></p></section><div id='report-alert'></div><section id='report-kpis' class='report-kpis'></section><div class='report-grid'><section class='card'><h2>Por barbeiro</h2><div id='report-barbers'></div></section><section class='card'><h2>Servicos mais usados</h2><div id='report-services'></div><small>O valor de servicos usa os precos cadastrados. Faturamento recebido vem do registro de pagamento.</small></section><section class='card'><h2>Formas de pagamento</h2><div id='report-payments'></div></section></div><p id='report-saved-at' class='report-saved-at'></p>";
 function load(){var chosen=$("report-month").value;if(!chosen){status("Escolha um mes para consultar.");return}var monthStart=chosen+"-01";status("Carregando resumo do Supabase...");$("report-load").disabled=true;sb.rpc("admin_monthly_dashboard",{p_month:monthStart}).then(function(r){$("report-load").disabled=false;if(r.error){status("Nao foi possivel carregar. Aplique a migracao mensal de financeiro e tente novamente.");return}var data=r.data||{},live=data.live||{},saved=data.saved||null,liveCount=Number(live.completed_appointments)||0,savedCount=saved?Number(saved.completed_appointments)||0:0,useSaved=!!saved&&(!data.changes_since_save||liveCount<savedCount),source=useSaved?saved:live;
  var done=Number(source.completed_appointments)||0,services=Number(source.service_count)||0,revenue=Number(source.revenue_cents)||0,missing=Number(source.missing_payment_count)||0;
  $("report-kpis").innerHTML="<article class='card'><small>Cortes concluidos</small><b>"+done+"</b></article><article class='card'><small>Servicos realizados</small><b>"+services+"</b></article><article class='card'><small>Total recebido</small><b>"+reportMoney(revenue)+"</b></article><article class='card'><small>Sem pagamento registrado</small><b>"+missing+"</b></article>";
  var barberRows=source.barbers||source.barber_summary||[],serviceRows=source.services||source.service_summary||[],paymentRows=source.payments||source.payment_summary||[];
  reportTable("report-barbers",["Barbeiro","Cortes","Recebido","Pendente"],barberRows.map(function(x){return[x.barber_name,x.completed_appointments,reportMoney(x.revenue_cents),x.missing_payment_count]}));
  reportTable("report-services",["Servico","Usos","Valor de tabela"],serviceRows.map(function(x){return[x.service_name,x.quantity,reportMoney(x.listed_total_cents)]}));
  var methodNames={pix:"Pix",cash:"Dinheiro",credit:"Credito",debit:"Debito",transfer:"Transferencia",mixed:"Misto",other:"Outro",no_charge:"Sem cobranca"};
  reportTable("report-payments",["Forma","Pagamentos","Recebido"],paymentRows.map(function(x){return[methodNames[x.payment_method]||x.payment_method,x.count,reportMoney(x.amount_cents)]}));
  var warnings=[];if(Number(data.expiring_count)>0){var date=data.earliest_expiry?new Date(data.earliest_expiry).toLocaleDateString("pt-BR",{timeZone:"America/Sao_Paulo"}):"nos proximos dias";warnings.push("<strong>Atencao:</strong> "+data.expiring_count+" registros detalhados serao excluidos ate "+esc(date)+" (limite de 33 dias; cancelamentos seguem o prazo de 7 dias). Depois da exclusao, nao ha recuperacao. Salve o relatorio mensal antes do prazo.")}
  if(done>0&&!saved)warnings.push("Este mes ainda nao tem um relatorio salvo. Salve uma copia agregada para manter os totais apos a exclusao dos detalhes.");
  if(saved&&data.changes_since_save)warnings.push(useSaved?"O banco ja removeu parte dos detalhes deste mes. Mantivemos o relatorio salvo; a copia nao pode ser recalculada com os registros apagados.":"Ha atendimentos registrados depois do ultimo salvamento. Atualize o relatorio antes que os detalhes expirem.");
  if(missing>0)warnings.push(missing+" cortes concluidos estao sem valor/forma de pagamento. Eles contam nos cortes, mas nao no faturamento recebido.");
  $("report-alert").innerHTML=warnings.map(function(w){return "<div class='card report-warning'>"+w+"</div>"}).join("")||"<div class='card report-info'>Os dados detalhados de cada atendimento ficam por ate 33 dias. O relatorio salvo guarda somente totais agregados.</div>";
  var savedAt=saved&&saved.saved_at?new Date(saved.saved_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo"}):"";$("report-saved-at").textContent=savedAt?(useSaved?"Relatorio salvo em ":"Ultimo relatorio salvo em ")+savedAt+(useSaved?" ? exibindo a copia salva.":"."):"Nenhum relatorio salvo para este mes.");status(useSaved?"Exibindo o relatorio salvo.":(saved?"Exibindo os dados atuais; ha alteracoes para salvar.":"Resumo atualizado."));
 }).catch(function(){ $("report-load").disabled=false;status("Falha de conexao ao carregar o relatorio.")})}
 $("report-load").onclick=load;$("report-save").onclick=function(){var month=$("report-month").value;if(!month)return;status("Salvando a copia mensal...");$("report-save").disabled=true;sb.rpc("admin_save_monthly_report",{p_month:month+"-01"}).then(function(r){$("report-save").disabled=false;if(r.error){status("Nao foi possivel salvar. Confira a migracao mensal e tente novamente.");return}status(r.data&&r.data.preserved?"Os detalhes antigos ja foram apagados; mantivemos a copia mensal existente.":"Relatorio do mes salvo no banco.");load()}).catch(function(){$("report-save").disabled=false;status("Falha de conexao ao salvar o relatorio.")})};
 $("report-month").onchange=load;load()}
function subs(){sb.from("subscribers").select("id,email,consent_at,token").order("consent_at",{ascending:false}).limit(100).then(function(r){
 if(r.error){V.textContent="Não foi possível carregar os inscritos.";return}
 var rows=r.data||[];V.innerHTML="<p>Exibindo até 100 inscritos mais recentes ("+rows.length+" carregados). <button id='csv'>Exportar estes inscritos em CSV</button></p>";
 rows.forEach(function(s){var d=document.createElement("div");d.className="card";d.innerHTML=esc(s.email)+" · "+new Date(s.consent_at).toLocaleDateString("pt-BR")+" ";
  var b=document.createElement("button");b.className="del";b.textContent="Excluir";b.onclick=function(){if(confirm("Excluir este e-mail?"))sb.from("subscribers").delete().eq("id",s.id).then(subs)};d.appendChild(b);V.appendChild(d)});
 $("csv").onclick=function(){var base=location.origin+location.pathname.replace(/[^\/]*$/,"");
  var c="email,consentimento,link_descadastrar\n"+rows.map(function(s){return s.email+","+s.consent_at+","+base+"descadastrar.html?t="+s.token}).join("\n");
  var a=document.createElement("a");a.href=URL.createObjectURL(new Blob([c],{type:"text/csv"}));a.download="inscritos.csv";a.click()}})}
function bloqueios(){
 var lock=document.createElement("section");lock.className="card";lock.innerHTML="<h2>Agenda geral</h2><p id='booking-lock-state'>Verificando...</p><button id='booking-lock-toggle' type='button'>...</button>";
 var form=document.createElement("form");form.className="card";form.innerHTML="<h2>Fechar datas</h2><p>Escolha o primeiro e o ultimo dia fechado. As datas incluem o dia final.</p><label>De <input id='block-from' type='date' required></label> <label>Ate <input id='block-to' type='date' required></label> <label>Motivo <input id='block-reason' maxlength='120' placeholder='Ex.: Natal, feriado, ferias' required></label> <button type='submit'>Bloquear periodo</button>";
 var list=document.createElement("div");list.id="block-list";list.className="card";list.innerHTML="<h2>Periodos bloqueados</h2><p>Carregando...</p>";V.innerHTML="";V.appendChild(lock);V.appendChild(form);V.appendChild(list);
 function state(){sb.rpc("booking_open").then(function(r){if(r.error){$("booking-lock-state").textContent="Nao foi possivel ler o estado da agenda. Aplique a migracao da agenda.";$("booking-lock-toggle").disabled=true;return}var open=!!r.data;$("booking-lock-state").textContent=open?"Agenda aberta para novas reservas.":"Agenda trancada: nenhum cliente pode criar ou reagendar reservas.";$("booking-lock-toggle").textContent=open?"Trancar novas reservas":"Reabrir agenda";$("booking-lock-toggle").dataset.open=String(open)})}
 $("booking-lock-toggle").onclick=function(){var open=$("booking-lock-toggle").dataset.open==="true",enabled=!open;if(!confirm(enabled?"Reabrir a agenda para reservas?":"Trancar novas reservas? Reservas existentes serao mantidas."))return;sb.rpc("set_booking_enabled",{p_enabled:enabled}).then(function(r){if(r.error){msg("Nao foi possivel alterar a agenda.")}else{msg(enabled?"Agenda reaberta":"Agenda trancada");state()}})};
 form.onsubmit=function(e){e.preventDefault();var from=$("block-from").value,to=$("block-to").value;if(!from||!to||to<from){msg("Confira as datas do periodo.");return}var start=new Date(from+"T00:00:00-03:00"),end=new Date(new Date(to+"T00:00:00-03:00").getTime()+86400000);sb.auth.getUser().then(function(u){sb.from("blocked_times").insert({starts_at:start.toISOString(),ends_at:end.toISOString(),reason:$("block-reason").value.trim(),created_by:u.data.user&&u.data.user.id}).then(function(r){if(r.error){msg("Nao foi possivel bloquear as datas.");return}msg("Periodo bloqueado; os horarios foram fechados no banco.");form.reset();blockedList()})})};
 function blockedList(){sb.from("blocked_times").select("id,starts_at,ends_at,reason").order("starts_at",{ascending:false}).limit(100).then(function(r){if(r.error){list.innerHTML="<h2>Periodos bloqueados</h2><p>Nao foi possivel carregar os bloqueios.</p>";return}var rows=r.data||[];list.innerHTML="<h2>Periodos bloqueados</h2>"+(rows.length?rows.map(function(x){return "<article class='card'><b>"+new Date(x.starts_at).toLocaleDateString("pt-BR",{timeZone:"America/Sao_Paulo"})+" a " +new Date(new Date(x.ends_at).getTime()-86400000).toLocaleDateString("pt-BR",{timeZone:"America/Sao_Paulo"})+"</b><p>"+esc(x.reason||"Fechamento")+"</p></article>"}).join(""):"<p>Nenhum periodo bloqueado.</p>");if(rows.length===100)list.insertAdjacentHTML("beforeend","<p>Exibindo os 100 bloqueios mais recentes.</p>");list.querySelectorAll("article").forEach(function(article,i){var del=document.createElement("button");del.textContent="Remover bloqueio";del.className="del";del.onclick=function(){if(!confirm("Remover este bloqueio e liberar os horarios?"))return;sb.from("blocked_times").delete().eq("id",rows[i].id).then(function(d){d.error?msg("Nao foi possivel remover."):blockedList()})};article.appendChild(del)})})}
 state();blockedList();
}function show(t){document.querySelectorAll("nav button[data-t]").forEach(function(b){b.className=b.dataset.t===t?"on":""});V.textContent="Carregando…";t==="agenda"?agenda():t==="relatorios"?relatorios():t==="inscritos"?subs():t==="bloqueios"?bloqueios():grid(t)}
document.querySelectorAll("nav button[data-t]").forEach(function(b){b.onclick=function(){show(b.dataset.t)}});
})();
