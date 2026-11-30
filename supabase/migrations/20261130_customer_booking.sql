-- Agenda autenticada Rock & Navalha. Aplicar depois de schema.sql.
-- O fuso segue o endereço atual da barbearia (São José dos Campos).
create extension if not exists btree_gist;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null check (char_length(btrim(full_name)) between 2 and 100),
  phone text not null check (char_length(regexp_replace(phone, '\D', '', 'g')) between 10 and 15),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.services add column if not exists description text;

alter table public.appointments
  add column if not exists user_id uuid references auth.users(id) on delete set null,
  add column if not exists status text not null default 'confirmed',
  add column if not exists notes text,
  add column if not exists price_cents integer not null default 0 check (price_cents >= 0),
  add column if not exists cancelled_at timestamptz,
  add column if not exists updated_at timestamptz not null default now();
update public.services set price_cents=0 where price_cents is null;
alter table public.services alter column price_cents set not null;
alter table public.appointments drop constraint if exists appointments_status_check;
alter table public.appointments add constraint appointments_status_check
  check (status in ('pending','confirmed','in_progress','completed','cancelled','no_show'));
alter table public.appointments drop constraint if exists no_overlap;
alter table public.appointments drop constraint if exists appointments_no_overlap;
alter table public.appointments add constraint appointments_no_overlap
  exclude using gist (barber_id with =, tstzrange(starts_at, ends_at, '[)') with &&)
  where (status in ('pending','confirmed','in_progress'));
create index if not exists appointments_user_start_idx on public.appointments(user_id, starts_at desc);
create index if not exists appointments_start_status_idx on public.appointments(starts_at, status);

create table if not exists public.appointment_services (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments(id) on delete cascade,
  service_id uuid references public.services(id) on delete set null,
  service_name text not null,
  duration_min integer not null check (duration_min between 1 and 600),
  price_cents integer not null check (price_cents >= 0),
  created_at timestamptz not null default now()
);
create index if not exists appointment_services_appointment_idx on public.appointment_services(appointment_id);

create table if not exists public.blocked_times (
  id uuid primary key default gen_random_uuid(),
  barber_id uuid references public.barbers(id) on delete cascade,
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  reason text,
  check (ends_at > starts_at)
);
alter table public.blocked_times
  add column if not exists created_by uuid references auth.users(id) on delete set null,
  add column if not exists created_at timestamptz not null default now();
create index if not exists blocked_times_range_idx on public.blocked_times using gist (tstzrange(starts_at, ends_at, '[)'));

create table if not exists public.business_settings (
  id boolean primary key default true check (id),
  booking_enabled boolean not null default true,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id) on delete set null
);
insert into public.business_settings(id,booking_enabled) values(true,true) on conflict(id) do nothing;

create table if not exists public.appointment_history (
  id uuid primary key default gen_random_uuid(),
  appointment_id uuid not null references public.appointments(id) on delete cascade,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index if not exists appointment_history_appointment_idx on public.appointment_history(appointment_id, created_at desc);

create or replace function public.create_profile_for_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if nullif(btrim(new.raw_user_meta_data->>'full_name'),'') is not null
     and char_length(regexp_replace(coalesce(new.raw_user_meta_data->>'phone',''), '\D','','g')) between 10 and 15 then
    insert into public.profiles(id,full_name,phone)
    values(new.id,btrim(new.raw_user_meta_data->>'full_name'),regexp_replace(new.raw_user_meta_data->>'phone', '\D','','g'))
    on conflict(id) do nothing;
  end if;
  return new;
end $$;
drop trigger if exists on_auth_user_created_profile on auth.users;
create trigger on_auth_user_created_profile after insert on auth.users
  for each row execute function public.create_profile_for_new_user();
revoke all on function public.create_profile_for_new_user() from public,anon,authenticated;

-- Recria os helpers de permissao herdados com search_path vazio e grants explicitos.
create or replace function public.am_i_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.admins where user_id=auth.uid())
$$;
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select public.am_i_admin() and coalesce(auth.jwt()->>'aal','')='aal2'
$$;
revoke all on function public.am_i_admin() from public,anon;
revoke all on function public.is_admin() from public,anon;
grant execute on function public.am_i_admin() to authenticated;
grant execute on function public.is_admin() to authenticated;

alter table public.profiles enable row level security;
alter table public.appointment_services enable row level security;
alter table public.blocked_times enable row level security;
alter table public.business_settings enable row level security;
alter table public.appointment_history enable row level security;
alter table public.appointments enable row level security;
drop policy if exists "profile owner or admin" on public.profiles;
create policy "profile owner or admin" on public.profiles for all to authenticated
  using (id = auth.uid() or public.is_admin()) with check (id = auth.uid() or public.is_admin());
drop policy if exists "appointment owner or admin read" on public.appointments;
create policy "appointment owner or admin read" on public.appointments for select to authenticated
  using (user_id = auth.uid() or public.is_admin());
drop policy if exists "appointment owner or admin update" on public.appointments;
drop policy if exists "appointment services owner or admin read" on public.appointment_services;
create policy "appointment services owner or admin read" on public.appointment_services for select to authenticated
  using (exists(select 1 from public.appointments a where a.id=appointment_id and (a.user_id=auth.uid() or public.is_admin())));
drop policy if exists "appointment history owner or admin read" on public.appointment_history;
create policy "appointment history owner or admin read" on public.appointment_history for select to authenticated
  using (exists(select 1 from public.appointments a where a.id=appointment_id and (a.user_id=auth.uid() or public.is_admin())));
drop policy if exists "admin blocked times" on public.blocked_times;
create policy "admin blocked times" on public.blocked_times for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists "admin business settings" on public.business_settings;
create policy "admin business settings" on public.business_settings for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Remove acesso direto legado: reservas novas só podem ser feitas pela RPC abaixo.
revoke all on function public.book(uuid,uuid,date,text,text,text) from public, anon, authenticated;
revoke all on function public.taken_slots(date) from public, anon, authenticated;

create or replace function public.booking_open() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select booking_enabled from public.business_settings where id=true),false)
$$;
create or replace function public.set_booking_enabled(p_enabled boolean) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  update public.business_settings set booking_enabled=p_enabled,updated_at=now(),updated_by=auth.uid() where id=true;
end $$;
revoke all on function public.booking_open() from public,anon;
revoke all on function public.set_booking_enabled(boolean) from public,anon;
grant execute on function public.booking_open() to authenticated;
grant execute on function public.set_booking_enabled(boolean) to authenticated;

create or replace function public.booking_slots(p_day date, p_service_ids uuid[], p_barber uuid default null)
returns table(barber_id uuid, starts_at timestamptz, ends_at timestamptz, available boolean)
language plpgsql stable security definer set search_path = '' as $$
declare total_min integer; day_open time; day_close time; candidate timestamptz; candidate_end timestamptz; chosen record; is_open boolean;
begin
  select booking_enabled into is_open from public.business_settings where id=true;
  if not coalesce(is_open,false) then return; end if;
  if p_day < (now() at time zone 'America/Sao_Paulo')::date
     or p_day > (now() at time zone 'America/Sao_Paulo')::date + 30 then return; end if;
  if coalesce(cardinality(p_service_ids),0) < 1 or cardinality(p_service_ids)>8 then return; end if;
  select sum(duration_min)::int into total_min from public.services where id=any(p_service_ids) and active;
  if total_min is null or (select count(*) from public.services where id=any(p_service_ids) and active) <> cardinality(p_service_ids) then return; end if;
  select opens,closes into day_open,day_close from public.hours where weekday=extract(dow from p_day)::int;
  if day_open is null or day_close is null then return; end if;
  candidate := (p_day + day_open) at time zone 'America/Sao_Paulo';
  while candidate + total_min * interval '1 minute' <= (p_day + day_close) at time zone 'America/Sao_Paulo' loop
    candidate_end := candidate + total_min * interval '1 minute';
    if candidate >= now()+interval '30 minutes' then
      for chosen in select b.id from public.barbers b where b.active and (p_barber is null or b.id=p_barber) order by b.name loop
        barber_id := chosen.id; starts_at := candidate; ends_at := candidate_end;
        available := not exists(select 1 from public.appointments a where a.barber_id=chosen.id
          and a.status in ('pending','confirmed','in_progress') and tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(candidate,candidate_end,'[)'))
          and not exists(select 1 from public.blocked_times bt where (bt.barber_id is null or bt.barber_id=chosen.id)
          and tstzrange(bt.starts_at,bt.ends_at,'[)') && tstzrange(candidate,candidate_end,'[)'));
        return next;
      end loop;
    end if;
    candidate := candidate + interval '20 minutes';
  end loop;
end $$;

create or replace function public.book_appointment(p_service_ids uuid[], p_barber uuid, p_starts_at timestamptz, p_notes text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid:=auth.uid(); prof public.profiles%rowtype; total_min integer; total_price integer; finish_at timestamptz; b uuid; appt uuid; svc record; slot_ok boolean;
begin
  if uid is null then raise exception 'login_obrigatorio'; end if;
  if coalesce(cardinality(p_service_ids),0)<1 or cardinality(p_service_ids)>8 then raise exception 'servicos_invalidos'; end if;
  if p_starts_at < now()+interval '30 minutes' or p_starts_at > now()+interval '30 days' then raise exception 'data_invalida'; end if;
  select * into prof from public.profiles where id=uid;
  if prof.id is null then raise exception 'perfil_incompleto'; end if;
  if (select count(*) from public.services where id=any(p_service_ids) and active)<>cardinality(p_service_ids) then raise exception 'servicos_invalidos'; end if;
  select sum(duration_min)::int,sum(price_cents)::int into total_min,total_price from public.services where id=any(p_service_ids) and active;
  finish_at:=p_starts_at+total_min*interval '1 minute';
  select bs.barber_id into b from public.booking_slots((p_starts_at at time zone 'America/Sao_Paulo')::date,p_service_ids,p_barber) bs
    where bs.starts_at=p_starts_at and bs.available limit 1;
  if b is null then raise exception 'indisponivel'; end if;
  insert into public.appointments(service_id,service_name,barber_id,starts_at,ends_at,name,phone,user_id,status,notes,price_cents)
    values(p_service_ids[1],(select name from public.services where id=p_service_ids[1]),b,p_starts_at,finish_at,prof.full_name,prof.phone,uid,'confirmed',nullif(left(btrim(coalesce(p_notes,'')),1000),''),total_price)
    returning id into appt;
  for svc in select id,name,duration_min,price_cents from public.services where id=any(p_service_ids) loop
    insert into public.appointment_services(appointment_id,service_id,service_name,duration_min,price_cents)
      values(appt,svc.id,svc.name,svc.duration_min,svc.price_cents);
  end loop;
  insert into public.appointment_history(appointment_id,actor_id,action) values(appt,uid,'created');
  return appt;
exception when exclusion_violation or unique_violation then raise exception 'indisponivel';
end $$;

create or replace function public.cancel_my_appointment(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype;
begin
  if auth.uid() is null then raise exception 'login_obrigatorio'; end if;
  select * into a from public.appointments where id=p_appointment and user_id=auth.uid() for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.status not in ('pending','confirmed') or a.starts_at <= now()+interval '2 hours' then raise exception 'prazo_cancelamento_encerrado'; end if;
  update public.appointments set status='cancelled',cancelled_at=now(),updated_at=now() where id=a.id;
  insert into public.appointment_history(appointment_id,actor_id,action,details) values(a.id,auth.uid(),'cancelled',jsonb_build_object('previous_status',a.status));
end $$;

create or replace function public.admin_set_appointment_status(p_appointment uuid,p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  if p_status not in ('pending','confirmed','in_progress','completed','cancelled','no_show') then raise exception 'status_invalido'; end if;
  select * into a from public.appointments where id=p_appointment for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  update public.appointments set status=p_status,cancelled_at=case when p_status='cancelled' then coalesce(cancelled_at,now()) else null end,updated_at=now() where id=a.id;
  if a.status<>p_status then
    insert into public.appointment_history(appointment_id,actor_id,action,details)
      values(a.id,auth.uid(),'status_changed',jsonb_build_object('from',a.status,'to',p_status));
  end if;
end $$;

create or replace function public.reschedule_my_appointment(p_appointment uuid,p_starts_at timestamptz)
returns uuid language plpgsql security definer set search_path = '' as $$
declare old_appt public.appointments%rowtype; prof public.profiles%rowtype; ids uuid[]; mins integer; price integer; end_at timestamptz; new_barber uuid; new_id uuid; svc record;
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
  -- The cancellation and replacement share one transaction. Any validation or conflict error rolls both changes back.
  update public.appointments set status='cancelled',cancelled_at=now(),updated_at=now() where id=old_appt.id;
  select bs.barber_id into new_barber from public.booking_slots((p_starts_at at time zone 'America/Sao_Paulo')::date,ids,old_appt.barber_id) bs
    where bs.starts_at=p_starts_at and bs.available limit 1;
  if new_barber is null then raise exception 'indisponivel'; end if;
  select sum(duration_min)::int,sum(price_cents)::int into mins,price from public.services where id=any(ids) and active;
  if mins is null or (select count(*) from public.services where id=any(ids) and active)<>cardinality(ids) then raise exception 'servicos_indisponiveis'; end if;
  end_at:=p_starts_at+mins*interval '1 minute';
  insert into public.appointments(service_id,service_name,barber_id,starts_at,ends_at,name,phone,user_id,status,notes,price_cents)
    values(ids[1],(select name from public.services where id=ids[1]),new_barber,p_starts_at,end_at,prof.full_name,prof.phone,auth.uid(),'confirmed',old_appt.notes,price)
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
end $$;

revoke all on function public.booking_slots(date,uuid[],uuid) from public,anon;
revoke all on function public.book_appointment(uuid[],uuid,timestamptz,text) from public,anon;
revoke all on function public.cancel_my_appointment(uuid) from public,anon;
revoke all on function public.admin_set_appointment_status(uuid,text) from public,anon;
revoke all on function public.reschedule_my_appointment(uuid,timestamptz) from public,anon;
grant execute on function public.booking_slots(date,uuid[],uuid) to authenticated;
grant execute on function public.book_appointment(uuid[],uuid,timestamptz,text) to authenticated;
grant execute on function public.cancel_my_appointment(uuid) to authenticated;
grant execute on function public.admin_set_appointment_status(uuid,text) to authenticated;
grant execute on function public.reschedule_my_appointment(uuid,timestamptz) to authenticated;

-- Preserva o histórico necessário à área do cliente e aos relatórios.
do $$ declare j record; begin
  for j in select jobid from cron.job where jobname='limpar-agendamentos' loop perform cron.unschedule(j.jobid); end loop;
end $$;
