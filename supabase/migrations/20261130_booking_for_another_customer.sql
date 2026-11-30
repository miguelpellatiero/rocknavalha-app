-- Permite reservar para outra pessoa sem trocar o titular da conta.
-- Aplicar depois de 20261130_customer_booking.sql e 20261130_one_active_booking_per_customer.sql.

create or replace function public.book_appointment(
  p_service_ids uuid[],
  p_barber uuid,
  p_starts_at timestamptz,
  p_notes text,
  p_customer_name text,
  p_customer_phone text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  uid uuid := auth.uid();
  prof public.profiles%rowtype;
  total_min integer;
  total_price integer;
  finish_at timestamptz;
  b uuid;
  appt uuid;
  svc record;
  customer_name text;
  customer_phone text;
begin
  if uid is null then raise exception 'login_obrigatorio'; end if;
  if coalesce(cardinality(p_service_ids),0)<1 or cardinality(p_service_ids)>8 then raise exception 'servicos_invalidos'; end if;
  if p_starts_at < now()+interval '30 minutes' or p_starts_at > now()+interval '30 days' then raise exception 'data_invalida'; end if;

  select * into prof from public.profiles where id=uid;
  if prof.id is null then raise exception 'perfil_incompleto'; end if;

  if p_customer_name is null and p_customer_phone is null then
    customer_name := prof.full_name;
    customer_phone := prof.phone;
  else
    customer_name := btrim(coalesce(p_customer_name,''));
    customer_phone := btrim(coalesce(p_customer_phone,''));
    if char_length(customer_name) not between 2 and 100
       or char_length(regexp_replace(customer_phone, '\D', '', 'g')) not between 10 and 15 then
      raise exception 'dados_cliente_invalidos';
    end if;
  end if;

  if (select count(*) from public.services where id=any(p_service_ids) and active)<>cardinality(p_service_ids) then raise exception 'servicos_invalidos'; end if;
  select sum(duration_min)::int,sum(price_cents)::int into total_min,total_price from public.services where id=any(p_service_ids) and active;
  finish_at:=p_starts_at+total_min*interval '1 minute';
  select bs.barber_id into b from public.booking_slots((p_starts_at at time zone 'America/Sao_Paulo')::date,p_service_ids,p_barber) bs
    where bs.starts_at=p_starts_at and bs.available limit 1;
  if b is null then raise exception 'indisponivel'; end if;

  insert into public.appointments(service_id,service_name,barber_id,starts_at,ends_at,name,phone,user_id,status,notes,price_cents)
    values(p_service_ids[1],(select name from public.services where id=p_service_ids[1]),b,p_starts_at,finish_at,customer_name,customer_phone,uid,'confirmed',nullif(left(btrim(coalesce(p_notes,'')),1000),''),total_price)
    returning id into appt;
  for svc in select id,name,duration_min,price_cents from public.services where id=any(p_service_ids) loop
    insert into public.appointment_services(appointment_id,service_id,service_name,duration_min,price_cents)
      values(appt,svc.id,svc.name,svc.duration_min,svc.price_cents);
  end loop;
  insert into public.appointment_history(appointment_id,actor_id,action) values(appt,uid,'created');
  return appt;
exception when exclusion_violation or unique_violation then raise exception 'indisponivel';
end;
$$;

revoke all on function public.book_appointment(uuid[],uuid,timestamptz,text,text,text) from public,anon;
grant execute on function public.book_appointment(uuid[],uuid,timestamptz,text,text,text) to authenticated;

-- Reagendamentos conservam o titular e contato escolhidos na reserva original.
create or replace function public.reschedule_my_appointment(p_appointment uuid,p_starts_at timestamptz)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  old_appt public.appointments%rowtype;
  prof public.profiles%rowtype;
  ids uuid[];
  mins integer;
  price integer;
  end_at timestamptz;
  new_barber uuid;
  new_id uuid;
  svc record;
begin
  if auth.uid() is null then raise exception 'login_obrigatorio'; end if;
  select * into old_appt from public.appointments where id=p_appointment and user_id=auth.uid() for update;
  if old_appt.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if old_appt.status not in ('pending','confirmed') or old_appt.starts_at<=now()+interval '2 hours' then raise exception 'prazo_reagendamento_encerrado'; end if;
  if p_starts_at < now()+interval '30 minutes' or p_starts_at > now()+interval '30 days' then raise exception 'data_invalida'; end if;

  select array_agg(service_id order by created_at),sum(duration_min)::int,sum(price_cents)::int
    into ids,mins,price from public.appointment_services where appointment_id=old_appt.id;
  if ids is null then ids:=array[old_appt.service_id]; end if;
  if coalesce(cardinality(ids),0)<1 or array_position(ids,null) is not null then raise exception 'servicos_invalidos'; end if;
  select * into prof from public.profiles where id=auth.uid();
  if prof.id is null then raise exception 'perfil_incompleto'; end if;

  update public.appointments set status='cancelled',cancelled_at=now(),updated_at=now() where id=old_appt.id;
  select bs.barber_id into new_barber from public.booking_slots((p_starts_at at time zone 'America/Sao_Paulo')::date,ids,old_appt.barber_id) bs
    where bs.starts_at=p_starts_at and bs.available limit 1;
  if new_barber is null then raise exception 'indisponivel'; end if;
  select sum(duration_min)::int,sum(price_cents)::int into mins,price from public.services where id=any(ids) and active;
  if mins is null or (select count(*) from public.services where id=any(ids) and active)<>cardinality(ids) then raise exception 'servicos_indisponiveis'; end if;
  end_at:=p_starts_at+mins*interval '1 minute';

  insert into public.appointments(service_id,service_name,barber_id,starts_at,ends_at,name,phone,user_id,status,notes,price_cents)
    values(ids[1],(select name from public.services where id=ids[1]),new_barber,p_starts_at,end_at,old_appt.name,old_appt.phone,auth.uid(),'confirmed',old_appt.notes,price)
    returning id into new_id;
  for svc in select id,name,duration_min,price_cents from public.services where id=any(ids) loop
    insert into public.appointment_services(appointment_id,service_id,service_name,duration_min,price_cents)
      values(new_id,svc.id,svc.name,svc.duration_min,svc.price_cents);
  end loop;
  insert into public.appointment_history(appointment_id,actor_id,action,details)
    values(old_appt.id,auth.uid(),'rescheduled',jsonb_build_object('replacement_id',new_id));
  insert into public.appointment_history(appointment_id,actor_id,action,details)
    values(new_id,auth.uid(),'created',jsonb_build_object('replaces_id',old_appt.id));
  return new_id;
end;
$$;

revoke all on function public.reschedule_my_appointment(uuid,timestamptz) from public,anon;
grant execute on function public.reschedule_my_appointment(uuid,timestamptz) to authenticated;
