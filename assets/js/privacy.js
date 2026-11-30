(function(){
  var notice=document.getElementById("cookie-notice"),button=document.getElementById("cookie-notice-dismiss");
  if(!notice||!button)return;
  try{if(localStorage.getItem("rn_cookie_notice_v1")==="seen")return}catch(ignore){}
  notice.hidden=false;
  button.addEventListener("click",function(){notice.hidden=true;try{localStorage.setItem("rn_cookie_notice_v1","seen")}catch(ignore){}});
})();
