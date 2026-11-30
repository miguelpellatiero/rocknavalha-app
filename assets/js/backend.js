// Supabase + app instalavel. As reservas sao feitas apenas pela agenda autenticada.
(function(){
var C=window.RN_CONFIG||{},ok=C.url&&C.key&&C.url.indexOf("SEU-")<0&&window.supabase;
var sb=ok?supabase.createClient(C.url,C.key,{auth:{persistSession:false,autoRefreshToken:false}}):null;
var L=document.createElement("link");L.rel="stylesheet";L.href="assets/css/extra.css";document.head.appendChild(L);
function $(i){return document.getElementById(i)}
function esc(t){return String(t).replace(/[&<>"]/g,function(c){return{"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]})}
function brl(c){return(c/100).toLocaleString("pt-BR",{style:"currency",currency:"BRL"})}
var QUALQUER="Qualquer profissional",svcs=[],bars=[],cache={};
function barId(n){return(bars.filter(function(b){return b.name===n})[0]||{}).id||null}

// rodapé + newsletter
var fw=document.querySelector("footer .wrap");if(fw)fw.insertAdjacentHTML("beforeend",' · <a href="privacidade.html">Privacidade</a>');
var loc=$("local"),ns=document.createElement("section");ns.id="novidades";
ns.innerHTML='<div class="wrap"><h2>Receba novidades</h2><p>Promoções e avisos da barbearia por e-mail. Sem spam, e você sai quando quiser.</p><form id="news" class="news"><input id="news-hp" class="hp" tabindex="-1" autocomplete="off" aria-hidden="true"><input id="news-mail" type="email" required maxlength="120" placeholder="Seu e-mail" autocomplete="email" aria-label="Seu e-mail"><label class="chk"><input id="news-ok" type="checkbox" required><span>Concordo em receber e-mails promocionais e aceito a <a href="privacidade.html">política de privacidade</a>.</span></label><button class="btn" type="submit">Quero receber</button><p id="news-msg" role="status"></p></form></div>';
if(loc)loc.parentNode.insertBefore(ns,loc);
$("news").onsubmit=function(e){e.preventDefault();var m=$("news-msg");
  if($("news-hp").value)return;
  if(!sb){m.textContent="Cadastro indisponível no momento.";return}
  sb.rpc("subscribe",{p_email:$("news-mail").value}).then(function(r){
    m.textContent=r.error?"E-mail inválido ou indisponível agora.":"Pronto! Você vai receber nossas novidades.";
    if(!r.error)$("news").reset()})};

// instalar como app
var dp,ib=document.createElement("button"),sa=matchMedia("(display-mode: standalone)").matches||navigator.standalone;
try{if(localStorage.getItem("rn_inst")==="1")sa=true}catch(e){}ib.id="inst";ib.className="btn ghost";ib.textContent="Instalar app";ib.hidden=true;document.body.appendChild(ib);
addEventListener("beforeinstallprompt",function(e){e.preventDefault();dp=e;ib.hidden=!!sa});
if(/iphone|ipad|ipod/i.test(navigator.userAgent)&&!sa)ib.hidden=false;
function mk(){ib.hidden=true;try{localStorage.setItem("rn_inst","1")}catch(e){}}
addEventListener("appinstalled",mk);
ib.onclick=function(){if(dp){dp.prompt();dp.userChoice.then(function(c){if(c.outcome==="accepted")mk()});dp=null;ib.hidden=true}else{alert("No iPhone: toque em Compartilhar e depois em “Adicionar à Tela de Início”.");mk()}};
if("serviceWorker"in navigator)addEventListener("load",function(){navigator.serviceWorker.register("sw.js")});

if(!sb)return;
try{
// Catalogo e horarios informativos do site. Reservas sao feitas na agenda da pagina inicial.
Promise.all([sb.from("services").select("id,name,price_cents,duration_min").eq("active",true).order("sort").order("name").limit(100),sb.from("hours").select("*").order("weekday").limit(7),sb.from("plans").select("name,price_cents,details").eq("active",true).order("name").limit(100)]).then(function(r){
  if(r[0].error||r[1].error){console.error("Falha ao carregar catalogo publico do Supabase",r[0].error||r[1].error);return}
  var svcs=r[0].data||[],hrs=r[1].data||[],plans=r[2].data||[];
  if(svcs.length){SERVICOS=svcs.map(function(s){return s.name});$("lista").innerHTML=svcs.map(function(s){return "<li>"+esc(s.name)+(s.price_cents!=null?" <b>"+brl(s.price_cents)+"</b>":"")+"</li>"}).join("")}
  if(hrs.length){hrs.forEach(function(h){HORARIO[h.weekday]=h.opens?[parseInt(h.opens,10),parseInt(h.closes,10)]:null});$("horarios").innerHTML=[2,3,4,5,6,0,1].map(function(d){var h=HORARIO[d];return "<tr><td>"+NOMES[d]+"</td><td>"+(h?pad(h[0])+":00 - "+pad(h[1])+":00":"Fechado")+"</td></tr>"}).join("")}
  if(r[2].error){console.error("Falha ao carregar pacotes do Supabase",r[2].error);return}
  if(plans.length){var section=document.createElement("section");section.id="pacote";section.innerHTML='<div class="wrap plan-list">'+plans.map(function(plan){return '<div class="plan"><h2>'+esc(plan.name)+'</h2><div class="price">'+brl(plan.price_cents)+'</div>'+(plan.details?"<p>"+esc(plan.details)+"</p>":"")+'<a class="btn" target="_blank" rel="noopener" href="https://wa.me/'+window.WHATS+"?text="+encodeURIComponent("Ola! Quero saber mais sobre o "+plan.name)+'">Quero o pacote</a></div>'}).join("")+'</div>';var av=$("avaliacoes");if(av)av.parentNode.insertBefore(section,av)}
}).catch(function(err){console.error("Falha ao carregar catalogo do Supabase",err)});}catch(err){console.warn("Falha na inicializacao do catalogo:",err)}
})();
