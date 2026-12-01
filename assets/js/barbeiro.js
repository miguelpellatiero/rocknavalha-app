(function(){
  "use strict";
  var cfg=window.RN_CONFIG||{};
  if("serviceWorker" in navigator)window.addEventListener("load",function(){navigator.serviceWorker.register("./sw.js").catch(function(){})});
  if(!cfg.url||!cfg.key||!window.supabase){document.getElementById("login-message").textContent="O Supabase ainda não está configurado.";return}
  var db=supabase.createClient(cfg.url,cfg.key,{auth:{storage:window.sessionStorage,persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}});
  var $=function(id){return document.getElementById(id)}, barberId=null, services=[],loadingUser="",authorizedUser="";
  var esc=function(value){return String(value==null?"":value).replace(/[&<>"']/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]})};
  var say=function(id,text){$(id).textContent=text||""};
  var saoPauloDate=function(date){return new Intl.DateTimeFormat("en-CA",{timeZone:"America/Sao_Paulo",year:"numeric",month:"2-digit",day:"2-digit"}).format(date||new Date())};
  var saoPauloInstant=function(day,time){return new Date(day+"T"+time+":00-03:00").toISOString()};
  var money=function(cents){return((Number(cents)||0)/100).toLocaleString("pt-BR",{style:"currency",currency:"BRL"})};
  var statusNames={pending:"Pendente",confirmed:"Confirmado",in_progress:"Em atendimento",completed:"Concluído",cancelled:"Cancelado",no_show:"Não compareceu"};

  $("google-login").onclick=function(){db.auth.signInWithOAuth({provider:"google",options:{redirectTo:location.origin+location.pathname}})};
  $("login-form").onsubmit=function(e){e.preventDefault();say("login-message","");db.auth.signInWithPassword({email:$("email").value.trim(),password:$("password").value}).then(function(r){if(r.error)say("login-message","E-mail ou senha incorretos.");else $("password").value=""})};
  $("logout").onclick=function(){db.auth.signOut().then(function(){location.reload()})};

  function showLogin(message){barberId=null;authorizedUser="";$("app").hidden=true;$("login").hidden=false;if(message)say("login-message",message)}
  async function openFor(session){
    if(!session||!session.user){showLogin("");return}
    if(authorizedUser===session.user.id&&!$("app").hidden)return;
    if(loadingUser===session.user.id)return;
    loadingUser=session.user.id;
    var result=await db.rpc("my_barber_id");
    if(loadingUser!==session.user.id)return;
    if(result.error||!result.data){loadingUser="";showLogin("Esta conta ainda não está vinculada a um perfil de barbeiro. Peça ao administrador para fazer o vínculo.");return}
    barberId=result.data;authorizedUser=session.user.id;$("login").hidden=true;$("app").hidden=false;$("barber-name").textContent="Conectado como "+(session.user.user_metadata&&session.user.user_metadata.full_name||session.user.email||"barbeiro");
    loadingUser="";await loadServices();await showView("agenda");
  }
  db.auth.onAuthStateChange(function(event,session){if(event==="SIGNED_OUT"){showLogin("");return}if(event==="INITIAL_SESSION"||event==="SIGNED_IN"||event==="TOKEN_REFRESHED")setTimeout(function(){openFor(session)},0)});
  db.auth.getSession().then(function(result){openFor(result.data&&result.data.session)});

  async function loadServices(){
    var r=await db.from("services").select("id,name,price_cents,duration_min").eq("active",true).order("sort").order("name").limit(100);
    if(r.error){$("service-options").textContent="Não foi possível carregar os serviços.";return}
    services=r.data||[];
    $("service-options").innerHTML=services.length?services.map(function(s){return '<label><input type="checkbox" name="service" value="'+esc(s.id)+'"><span>'+esc(s.name)+' · '+money(s.price_cents)+'</span></label>'}).join(""):"Nenhum serviço ativo no momento.";
  }

  function shiftAgendaDay(day,offset){var p=day.split("-").map(Number),d=new Date(Date.UTC(p[0],p[1]-1,p[2]+offset));return d.getUTCFullYear()+"-"+String(d.getUTCMonth()+1).padStart(2,"0")+"-"+String(d.getUTCDate()).padStart(2,"0")}
  var todayKey=saoPauloDate(),agendaState={month:todayKey.slice(0,7),selected:todayKey},calendarMin=shiftAgendaDay(todayKey,-33),calendarMax=shiftAgendaDay(todayKey,30);
  function utcAgendaDate(key){var p=key.split("-").map(Number);return new Date(Date.UTC(p[0],p[1]-1,p[2],12))}
  function monthGridStart(month){var first=month+"-01",offset=(utcAgendaDate(first).getUTCDay()+6)%7;return shiftAgendaDay(first,-offset)}
  function monthOffset(month,offset){var p=month.split("-").map(Number);return new Date(Date.UTC(p[0],p[1]-1+offset,1,12)).toISOString().slice(0,7)}
  function openAgendaDay(day){
    agendaState.selected=day;
    $("barber-calendar-view").hidden=true;$("barber-day-view").hidden=false;
    $("selected-day-title").textContent=utcAgendaDate(day).toLocaleDateString("pt-BR",{timeZone:"UTC",weekday:"long",day:"numeric",month:"long",year:"numeric"});
    window.scrollTo(0,0);loadAgenda();
  }
  async function loadCalendar(){
    var month=agendaState.month,gridStart=monthGridStart(month),gridEnd=shiftAgendaDay(gridStart,42),start=saoPauloInstant(gridStart,"00:00"),end=saoPauloInstant(gridEnd,"00:00"),weekAgo=new Date(Date.now()-7*86400000).toISOString();
    $("calendar-month").value=month;
    var select="id,service_name,price_cents,starts_at,ends_at,name,phone,status,cancelled_at,appointment_financials(amount_cents,payment_method,completion_notes,completed_at)";
    var results=await Promise.all([
      db.from("appointments").select(select).eq("barber_id",barberId).gte("starts_at",start).lt("starts_at",end).order("starts_at").limit(1000),
      db.from("appointments").select(select).eq("barber_id",barberId).eq("status","cancelled").gte("cancelled_at",weekAgo).order("cancelled_at",{ascending:false}).limit(50)
    ]);
    if(results[0].error||results[1].error){$("calendar-grid").textContent="Não foi possível carregar a agenda. Confira as migrações e tente novamente.";return}
    var rows=results[0].data||[],cancelled=results[1].data||[],counts={},monthAppointments=0,monthCancelled=0;
    rows.forEach(function(a){var key=saoPauloDate(new Date(a.starts_at));counts[key]=counts[key]||{appointments:0,cancelled:0};if(a.status==="cancelled"){counts[key].cancelled++;if(key.slice(0,7)===month)monthCancelled++}else{counts[key].appointments++;if(key.slice(0,7)===month)monthAppointments++}});
    var selected=counts[agendaState.selected]||{appointments:0,cancelled:0};
    $("calendar-summary").innerHTML="<article><small>Dia selecionado</small><b>"+selected.appointments+" horário"+(selected.appointments===1?"":"s")+"</b></article><article><small>Agendamentos no mês</small><b>"+monthAppointments+"</b></article><article><small>Cancelamentos no mês</small><b>"+monthCancelled+"</b></article>";
    var grid=$("calendar-grid");grid.innerHTML="";
    for(var i=0;i<42;i++){
      var key=shiftAgendaDay(gridStart,i),entry=counts[key]||{appointments:0,cancelled:0},inside=key.slice(0,7)===month,button=document.createElement("button");
      button.type="button";button.className="calendar-date"+(inside?"":" outside-month")+(key===agendaState.selected?" selected":"")+(key===todayKey?" today":"");
      button.setAttribute("role","gridcell");button.setAttribute("aria-pressed",String(key===agendaState.selected));button.setAttribute("aria-label",utcAgendaDate(key).toLocaleDateString("pt-BR",{timeZone:"UTC",day:"numeric",month:"long"})+", "+entry.appointments+" horários"+(entry.cancelled?", "+entry.cancelled+" cancelados":""));
      button.disabled=!inside||key<calendarMin||key>calendarMax;
      button.innerHTML="<b>"+Number(key.slice(-2))+"</b><span class='calendar-count'>"+entry.appointments+"</span><small class='calendar-count-label'>horários</small>"+(entry.cancelled?"<small>"+entry.cancelled+" cancelado"+(entry.cancelled===1?"":"s")+"</small>":"");
      button.onclick=function(selectedKey){return function(){openAgendaDay(selectedKey)}}(key);grid.appendChild(button)
    }
    var cancelledBox=$("calendar-cancelled");
    if(!cancelled.length)cancelledBox.textContent="Nenhum cancelamento nos últimos 7 dias.";
    else cancelledBox.innerHTML=cancelled.map(function(a){var when=new Date(a.starts_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",weekday:"short",day:"2-digit",month:"2-digit",hour:"2-digit",minute:"2-digit"});return "<p>"+esc(when)+" · "+esc(a.name)+" · "+esc(a.service_name)+"</p>"}).join("");
  }
  function financialRow(a){var f=a.appointment_financials;if(Array.isArray(f))return f[0]||null;return f||null}
  function applyAgendaFilter(){
    var filter=$("agenda-filter").value;
    document.querySelectorAll("#appointments [data-agenda-kind]").forEach(function(item){
      var kind=item.dataset.agendaKind;
      item.hidden=filter==="available"?kind!=="available":filter==="booked"?kind!=="booked":false;
    });
  }
  $("agenda-filter").onchange=applyAgendaFilter;
  async function loadAgenda(){
    var day=agendaState.selected,next=shiftAgendaDay(day,1),start=saoPauloInstant(day,"00:00"),end=saoPauloInstant(next,"00:00"),weekday=utcAgendaDate(day).getUTCDay();
    var select="id,service_name,price_cents,starts_at,ends_at,name,phone,status,cancelled_at,appointment_financials(amount_cents,payment_method,completion_notes,completed_at)";
    var results=await Promise.all([
      db.from("appointments").select(select).eq("barber_id",barberId).gte("starts_at",start).lt("starts_at",end).order("starts_at").limit(100),
      db.from("hours").select("weekday,opens,closes").eq("weekday",weekday).maybeSingle(),
      db.from("blocked_times").select("id,starts_at,ends_at,reason").eq("barber_id",barberId).lt("starts_at",end).gt("ends_at",start)
    ]);
    var holder=$("appointments");
    if(results.some(function(result){return result.error})){holder.textContent="Nao foi possivel carregar a agenda. Confira as migracoes e tente novamente.";return}
    var rows=results[0].data||[],hours=results[1].data,blocks=results[2].data||[],open=hours&&hours.opens?new Date(day+"T"+String(hours.opens).slice(0,8)+"-03:00"):null,close=hours&&hours.closes?new Date(day+"T"+String(hours.closes).slice(0,8)+"-03:00"):null,entries=[];
    var labels={pending:"Pendente",confirmed:"Confirmado",in_progress:"Em atendimento",completed:"Concluido",cancelled:"Cancelado",no_show:"Ausente"};
    var methods={pix:"Pix",cash:"Dinheiro",credit:"Credito",debit:"Debito",transfer:"Transferencia",mixed:"Misto",other:"Outro",no_charge:"Sem cobranca"};
    function appointmentHtml(a){
      var when=new Date(a.starts_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",weekday:"short",day:"2-digit",month:"2-digit",year:"numeric",hour:"2-digit",minute:"2-digit"}),until=new Date(a.ends_at).toLocaleTimeString("pt-BR",{timeZone:"America/Sao_Paulo",hour:"2-digit",minute:"2-digit"});
      var phone=a.phone.replace(/\D/g,"");if(phone.length<=11)phone="55"+phone;
      var f=financialRow(a),completed=a.status==="completed",cancelled=a.status==="cancelled",canComplete=["pending","confirmed","in_progress"].includes(a.status),opts=["pending","confirmed","in_progress","no_show"].map(function(key){return '<option value="'+key+'"'+(a.status===key?' selected':'')+'>'+labels[key]+'</option>'}).join("");
      var financialSummary=f?'<div class="barber-payment-summary"><b>Pagamento registrado</b><p>Valor: '+money(f.amount_cents)+' ? Forma: '+esc(methods[f.payment_method]||f.payment_method)+'</p>'+(f.completion_notes?'<p>Observacao: '+esc(f.completion_notes)+'</p>':'')+'<small>Concluido em '+esc(new Date(f.completed_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo"}))+'</small></div>':(completed?'<p class="barber-payment-warning">Corte concluido antes do novo controle financeiro. Registre o valor e a forma de pagamento para incluir no relatorio.</p>':'');
      var action=completed?(f?'':'<button type="button" data-open-completion="'+esc(a.id)+'">Registrar pagamento</button>'):cancelled?'<p>Agendamento cancelado pelo cliente.</p>':'<label>Status<select data-status-for="'+esc(a.id)+'">'+opts+'</select></label><button type="button" data-save-status="'+esc(a.id)+'">Salvar status</button>'+(canComplete?'<button type="button" data-open-completion="'+esc(a.id)+'"'+(new Date(a.starts_at)>Date.now()?' disabled':'')+'>Finalizar corte e registrar pagamento</button>':'');
      var form='<form class="barber-completion-form" data-completion-form="'+esc(a.id)+'" hidden><h3>Concluir corte</h3><label>Valor recebido (R$)<input name="amount" type="number" min="0" max="10000000" step="0.01" value="'+(Number(a.price_cents||0)/100).toFixed(2)+'" required></label><label>Forma de pagamento<select name="method" required><option value="pix">Pix</option><option value="cash">Dinheiro</option><option value="credit">Cartao de credito</option><option value="debit">Cartao de debito</option><option value="transfer">Transferencia</option><option value="mixed">Pagamento misto</option><option value="other">Outro</option><option value="no_charge">Sem cobranca</option></select></label><label>Observacao (opcional)<textarea name="notes" maxlength="500" rows="3"></textarea></label><button type="submit">Confirmar corte realizado</button><p role="status" aria-live="polite"></p></form>';
      return '<article class="barber-appointment" data-agenda-kind="'+(cancelled?"cancelled":"booked")+'"><p><b>'+esc(when)+"–"+esc(until)+'</b></p><p>'+esc(a.service_name)+'</p><p>Cliente: '+esc(a.name)+' ? <a href="https://wa.me/'+esc(phone)+'" target="_blank" rel="noopener">'+esc(a.phone)+'</a></p><p>Status: '+esc(labels[a.status]||a.status)+'</p>'+(a.status==="cancelled"&&a.cancelled_at?'<p>Cancelado em '+new Date(a.cancelled_at).toLocaleDateString("pt-BR")+'</p>':'')+financialSummary+action+form+'</article>';
    }
    if(open&&close&&close>open){
      var busy=[];
      rows.filter(function(a){return a.status!=="cancelled"}).forEach(function(a){busy.push({start:new Date(a.starts_at),end:new Date(a.ends_at),kind:"booked",appointment:a})});
      blocks.forEach(function(block){var blockStart=new Date(block.starts_at),blockEnd=new Date(block.ends_at);if(blockEnd>open&&blockStart<close)busy.push({start:blockStart<open?open:blockStart,end:blockEnd>close?close:blockEnd,kind:"blocked",reason:block.reason})});
      busy.sort(function(a,b){return a.start-b.start});var cursor=open,timeline=[];
      busy.forEach(function(item){if(item.end<=cursor)return;if(item.start>cursor)timeline.push({start:cursor,end:item.start,kind:"available"});if(item.kind==="blocked"&&timeline.length&&timeline[timeline.length-1].kind==="blocked"&&timeline[timeline.length-1].end>=item.start){if(item.end>timeline[timeline.length-1].end)timeline[timeline.length-1].end=item.end}else timeline.push(item);if(item.end>cursor)cursor=item.end});
      if(cursor<close)timeline.push({start:cursor,end:close,kind:"available"});
      timeline.forEach(function(item){
        if(item.kind==="booked"){entries.push({start:item.start,kind:"booked",html:appointmentHtml(item.appointment)});return}
        var from=item.start.toLocaleTimeString("pt-BR",{timeZone:"America/Sao_Paulo",hour:"2-digit",minute:"2-digit"}),to=item.end.toLocaleTimeString("pt-BR",{timeZone:"America/Sao_Paulo",hour:"2-digit",minute:"2-digit"}),kind=item.kind==="available"?"available":"blocked";
        entries.push({start:item.start,kind:kind,html:"<article class='day-time-row day-time-"+(kind==="available"?"free":"block")+"' data-agenda-kind='"+kind+"'><b>"+from+"–"+to+"</b><span>"+(kind==="available"?"Horário livre":"Bloqueado: "+esc(item.reason||"Agenda fechada"))+"</span></article>"});
      });
    }else{
      rows.filter(function(a){return a.status!=="cancelled"}).forEach(function(a){entries.push({start:new Date(a.starts_at),kind:"booked",html:appointmentHtml(a)})});
    }
    rows.filter(function(a){return a.status==="cancelled"}).forEach(function(a){entries.push({start:new Date(a.starts_at),kind:"cancelled",html:appointmentHtml(a)})});
    var dayStart=new Date(day+"T00:00:00-03:00");
    if(!entries.some(function(entry){return entry.kind==="available"}))entries.push({start:open||dayStart,kind:"available",html:"<p class='agenda-empty' data-agenda-kind='available'>Nenhum horário livre neste dia.</p>"});
    if(!entries.some(function(entry){return entry.kind==="booked"}))entries.push({start:close||open||dayStart,kind:"booked",html:"<p class='agenda-empty' data-agenda-kind='booked'>Nenhum horário preenchido neste dia.</p>"});
    entries.sort(function(a,b){return a.start-b.start});
    holder.innerHTML=entries.map(function(entry){return entry.html}).join("");
    applyAgendaFilter();
    holder.querySelectorAll("[data-save-status]").forEach(function(button){button.onclick=async function(){button.disabled=true;var appointment=button.dataset.saveStatus,status=holder.querySelector('[data-status-for="'+appointment+'"]').value;var result=await db.rpc("barber_set_appointment_status",{p_appointment:appointment,p_status:status});button.disabled=false;if(result.error){alert("Nao foi possivel salvar o status. Atualize a pagina e tente novamente.");return}await loadAgenda()}});
    holder.querySelectorAll("[data-open-completion]").forEach(function(button){button.onclick=function(){var form=holder.querySelector('[data-completion-form="'+button.dataset.openCompletion+'"]');form.hidden=!form.hidden;if(!form.hidden)form.querySelector('[name="amount"]').focus()}});
    holder.querySelectorAll("[data-completion-form]").forEach(function(form){form.onsubmit=async function(e){e.preventDefault();var button=form.querySelector('button[type="submit"]'),status=form.querySelector('[role="status"]'),amount=Number(String(form.elements.amount.value).replace(",","."));if(!Number.isFinite(amount)||amount<0||amount>10000000){status.textContent="Confira o valor recebido.";return}button.disabled=true;status.textContent="Salvando pagamento e conclusao...";var result=await db.rpc("barber_complete_appointment",{p_appointment:form.dataset.completionForm,p_amount_cents:Math.round(amount*100),p_payment_method:form.elements.method.value,p_notes:form.elements.notes.value.trim()||null});button.disabled=false;if(result.error){status.textContent=result.error.message.indexOf("agendamento_ainda_nao_iniciado")>=0?"Esse horario ainda nao comecou.":result.error.message.indexOf("pagamento_ja_registrado")>=0?"O pagamento desse corte ja foi registrado.":"Nao foi possivel registrar. Atualize a agenda e tente novamente.";return}await loadAgenda()}})
  }

  function toSaopauloISO(day,time){if(!day||!time)throw new Error("Informe data e hora.");return saoPauloInstant(day,time)}
  $("manual-form").onsubmit=async function(e){
    e.preventDefault();var ids=Array.from(document.querySelectorAll('input[name="service"]:checked')).map(function(input){return input.value});
    if(!ids.length){say("manual-message","Escolha pelo menos um serviço.");return}
    var start;try{start=toSaopauloISO($("appointment-date").value,$("appointment-time").value)}catch(err){say("manual-message",err.message);return}
    var button=this.querySelector('button[type="submit"]');button.disabled=true;say("manual-message","Salvando horário…");
    var result=await db.rpc("barber_create_appointment",{p_service_ids:ids,p_starts_at:start,p_name:$("client-name").value.trim(),p_phone:$("client-phone").value.trim(),p_notes:$("appointment-notes").value.trim()||null});
    button.disabled=false;
    if(result.error){var m=result.error.message||"";say("manual-message",m.indexOf("horario_indisponivel")>=0?"Esse horário já está ocupado. Escolha outro.":m.indexOf("fora_do_horario")>=0?"O horário está fora do funcionamento da barbearia.":m.indexOf("horario_bloqueado")>=0?"Esse período está bloqueado.":"Não foi possível salvar. Confira o cliente, os serviços e o horário.");return}
    this.reset();$("appointment-date").value=saoPauloDate();say("manual-message","Horário salvo na sua agenda.");await showView("agenda");
  };

  async function loadBlocks(){
    var result=await db.from("blocked_times").select("id,starts_at,ends_at,reason").eq("barber_id",barberId).gte("ends_at",new Date().toISOString()).order("starts_at").limit(50);
    var list=$("blocks-list");if(result.error){list.textContent="Não foi possível carregar seus bloqueios.";return}
    var rows=result.data||[];if(!rows.length){list.textContent="Você não tem períodos bloqueados.";return}
    list.innerHTML=rows.map(function(b){var from=new Date(b.starts_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",day:"2-digit",month:"2-digit",year:"numeric",hour:"2-digit",minute:"2-digit"}),to=new Date(b.ends_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",day:"2-digit",month:"2-digit",year:"numeric",hour:"2-digit",minute:"2-digit"});return '<article class="barber-block"><b>'+esc(from)+' até '+esc(to)+'</b><p>'+esc(b.reason||"Agenda fechada")+'</p><button type="button" data-remove-block="'+esc(b.id)+'">Remover bloqueio</button></article>'}).join("");
    list.querySelectorAll("[data-remove-block]").forEach(function(button){button.onclick=async function(){if(!confirm("Remover este bloqueio da sua agenda?"))return;button.disabled=true;var r=await db.from("blocked_times").delete().eq("id",button.dataset.removeBlock);if(r.error){button.disabled=false;alert("Não foi possível remover o bloqueio.");return}await loadBlocks()}});
  }
  $("block-form").onsubmit=async function(e){
    e.preventDefault();var from,to;try{from=toSaopauloISO($("block-start-date").value,$("block-start-time").value);to=toSaopauloISO($("block-end-date").value,$("block-end-time").value)}catch(err){say("block-message",err.message);return}
    var button=this.querySelector('button[type="submit"]');button.disabled=true;say("block-message","Salvando período…");
    var result=await db.rpc("barber_block_period",{p_starts_at:from,p_ends_at:to,p_reason:$("block-reason").value.trim()});button.disabled=false;
    if(result.error){var m=result.error.message||"";say("block-message",m.indexOf("periodo_com_agendamentos")>=0?"Já há um agendamento nesse período. Fale com o cliente antes de bloquear.":"Não foi possível bloquear. Confira as datas e o motivo.");return}
    this.reset();$("block-start-time").value="00:00";$("block-end-time").value="23:59";say("block-message","Período fechado na sua agenda.");await loadBlocks();
  };

  async function showView(name){
    document.querySelectorAll(".barber-view").forEach(function(view){view.hidden=view.id!=="view-"+name});
    document.querySelectorAll(".barber-nav [data-view]").forEach(function(button){button.classList.toggle("on",button.dataset.view===name)});
    if(name==="agenda"){$("barber-calendar-view").hidden=false;$("barber-day-view").hidden=true;await loadCalendar()}if(name==="bloqueios")await loadBlocks();
  }
  document.querySelectorAll(".barber-nav [data-view]").forEach(function(button){button.onclick=function(){showView(button.dataset.view)}});
  $("calendar-prev").onclick=function(){agendaState.month=monthOffset(agendaState.month,-1);agendaState.selected=agendaState.month+"-01";loadCalendar()};
  $("calendar-next").onclick=function(){agendaState.month=monthOffset(agendaState.month,1);agendaState.selected=agendaState.month+"-01";loadCalendar()};
  $("calendar-today").onclick=function(){agendaState.month=todayKey.slice(0,7);agendaState.selected=todayKey;loadCalendar()};
  $("calendar-month").onchange=function(){if(!this.value)return;agendaState.month=this.value;agendaState.selected=this.value===todayKey.slice(0,7)?todayKey:this.value+"-01";loadCalendar()};
  $("day-back").onclick=function(){$("barber-day-view").hidden=true;$("barber-calendar-view").hidden=false;loadCalendar();window.scrollTo(0,0)};
  $("appointment-date").value=saoPauloDate();$("appointment-time").value="09:00";
  var tomorrow=new Date(Date.now()+86400000),minDay=saoPauloDate(tomorrow);$("appointment-date").min=saoPauloDate();$("block-start-date").min=saoPauloDate();$("block-end-date").min=saoPauloDate();
  $("block-start-date").value=minDay;$("block-end-date").value=minDay;
})();
