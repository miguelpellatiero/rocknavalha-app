-- Portal de barbeiro: executar depois de 20261130_admin_retention_limits.sql.
-- O vínculo entre uma conta autenticada e um barbeiro deve ser feito pelo administrador.
create table if not exists public.barber_accounts (
  barber_id uuid primary key references public.barbers(id) on delete cascade,
  user_id uuid not null unique references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
create index if not exists appointments_barber_start_status_idx
  on public.appointments(barber_id, starts_at, status);
alter table public.barber_accounts enable row level security;
drop policy if exists "admin manage barber accounts" on public.barber_accounts;
create policy "admin manage barber accounts" on public.barber_accounts for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create or replace function public.my_barber_id()
returns uuid
language sql stable security definer set search_path = '' as $$
  select b.id from public.barbers b
  join public.barber_accounts ba on ba.barber_id = b.id
  where ba.user_id = auth.uid() and b.active
  limit 1
$$;
revoke all on function public.my_barber_id() from public, anon;
grant execute on function public.my_barber_id() to authenticated;

create or replace function public.admin_assign_barber(p_barber_id uuid, p_email text)
returns void language plpgsql security definer set search_path = '' as $$
declare target_user uuid;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  select u.id into target_user from auth.users u
    where lower(u.email) = lower(btrim(coalesce(p_email,''))) limit 1;
  if target_user is null then raise exception 'conta_nao_encontrada'; end if;
  if not exists(select 1 from public.barbers where id=p_barber_id) then raise exception 'barbeiro_nao_encontrado'; end if;
  insert into public.barber_accounts(barber_id,user_id) values(p_barber_id,target_user)
    on conflict (barber_id) do update set user_id=excluded.user_id;
exception when unique_violation then
  raise exception 'conta_ja_vinculada';
end $$;
revoke all on function public.admin_assign_barber(uuid,text) from public, anon;
grant execute on function public.admin_assign_barber(uuid,text) to authenticated;

drop policy if exists "appointment owner or admin read" on public.appointments;
create policy "appointment owner barber or admin read" on public.appointments for select to authenticated
  using (user_id = auth.uid() or public.is_admin() or barber_id = public.my_barber_id());

drop policy if exists "appointment services owner or admin read" on public.appointment_services;
create policy "appointment services owner barber or admin read" on public.appointment_services for select to authenticated
  using (exists (
    select 1 from public.appointments a where a.id = appointment_id
      and (a.user_id = auth.uid() or public.is_admin() or a.barber_id = public.my_barber_id())
  ));

drop policy if exists "appointment history owner or admin read" on public.appointment_history;
create policy "appointment history owner barber or admin read" on public.appointment_history for select to authenticated
  using (exists (
    select 1 from public.appointments a where a.id = appointment_id
      and (a.user_id = auth.uid() or public.is_admin() or a.barber_id = public.my_barber_id())
  ));

drop policy if exists "admin blocked times" on public.blocked_times;
create policy "admin manage blocked times" on public.blocked_times for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists "barber read visible blocked times" on public.blocked_times;
create policy "barber read visible blocked times" on public.blocked_times for select to authenticated
  using (barber_id = public.my_barber_id() or barber_id is null);
drop policy if exists "barber create own blocked times" on public.blocked_times;
create policy "barber create own blocked times" on public.blocked_times for insert to authenticated
  with check (barber_id = public.my_barber_id() and created_by = auth.uid());
drop policy if exists "barber delete own blocked times" on public.blocked_times;
create policy "barber delete own blocked times" on public.blocked_times for delete to authenticated
  using (barber_id = public.my_barber_id());

create or replace function public.barber_set_appointment_status(p_appointment uuid, p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype; barber uuid;
begin
  barber := public.my_barber_id();
  if barber is null then raise exception 'barbeiro_nao_vinculado'; end if;
  if p_status not in ('pending','confirmed','in_progress','completed','cancelled','no_show') then
    raise exception 'status_invalido';
  end if;
  select * into a from public.appointments where id = p_appointment and barber_id = barber for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  update public.appointments
    set status = p_status,
        cancelled_at = case when p_status = 'cancelled' then coalesce(cancelled_at, now()) else null end,
        updated_at = now()
    where id = a.id;
  if a.status <> p_status then
    insert into public.appointment_history(appointment_id, actor_id, action, details)
      values (a.id, auth.uid(), 'status_changed', jsonb_build_object('from', a.status, 'to', p_status));
  end if;
end $$;
revoke all on function public.barber_set_appointment_status(uuid,text) from public, anon;
grant execute on function public.barber_set_appointment_status(uuid,text) to authenticated;

create or replace function public.barber_create_appointment(
  p_service_ids uuid[], p_starts_at timestamptz, p_name text, p_phone text, p_notes text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  barber uuid; local_start timestamp; local_end timestamp; weekday integer;
  opens time; closes time; total_min integer; total_price integer; appt uuid; svc record;
  clean_name text := btrim(coalesce(p_name,'')); clean_phone text := regexp_replace(coalesce(p_phone,''), '\D', '', 'g');
begin
  barber := public.my_barber_id();
  if barber is null then raise exception 'barbeiro_nao_vinculado'; end if;
  if coalesce(cardinality(p_service_ids),0) < 1 or cardinality(p_service_ids) > 8 then raise exception 'servicos_invalidos'; end if;
  if char_length(clean_name) not between 2 and 60 or char_length(clean_phone) not between 10 and 15 then raise exception 'dados_cliente_invalidos'; end if;
  if p_starts_at < now() + interval '5 minutes' or p_starts_at > now() + interval '30 days' then raise exception 'data_invalida'; end if;
  if (select count(*) from public.services where id = any(p_service_ids) and active) <> cardinality(p_service_ids) then raise exception 'servicos_indisponiveis'; end if;
  select sum(duration_min)::integer, sum(price_cents)::integer into total_min,total_price
    from public.services where id = any(p_service_ids) and active;
  if total_min is null or total_min > 600 then raise exception 'servicos_invalidos'; end if;
  local_start := p_starts_at at time zone 'America/Sao_Paulo';
  local_end := (p_starts_at + total_min * interval '1 minute') at time zone 'America/Sao_Paulo';
  weekday := extract(dow from local_start)::integer;
  select h.opens,h.closes into opens,closes from public.hours h where h.weekday = weekday;
  if opens is null or closes is null or local_end::date <> local_start::date or local_start::time < opens or local_end::time > closes then raise exception 'fora_do_horario'; end if;
  if exists (
    select 1 from public.blocked_times bt
    where (bt.barber_id is null or bt.barber_id = barber)
      and tstzrange(bt.starts_at,bt.ends_at,'[)') && tstzrange(p_starts_at,p_starts_at + total_min * interval '1 minute','[)')
  ) then raise exception 'horario_bloqueado'; end if;
  insert into public.appointments(service_id,service_name,barber_id,starts_at,ends_at,name,phone,user_id,status,notes,price_cents)
    values(p_service_ids[1],(select s.name from public.services s where s.id=p_service_ids[1]),barber,p_starts_at,
      p_starts_at + total_min * interval '1 minute',clean_name,clean_phone,null,'confirmed',
      nullif(left(btrim(coalesce(p_notes,'')),1000),''),total_price)
    returning id into appt;
  for svc in
    select s.id,s.name,s.duration_min,s.price_cents
    from unnest(p_service_ids) with ordinality as chosen(id,ordinal)
    join public.services s on s.id=chosen.id and s.active
    order by chosen.ordinal
  loop
    insert into public.appointment_services(appointment_id,service_id,service_name,duration_min,price_cents)
      values(appt,svc.id,svc.name,svc.duration_min,svc.price_cents);
  end loop;
  insert into public.appointment_history(appointment_id,actor_id,action)
    values(appt,auth.uid(),'created_by_barber');
  return appt;
exception when exclusion_violation or unique_violation then
  raise exception 'horario_indisponivel';
end $$;
revoke all on function public.barber_create_appointment(uuid[],timestamptz,text,text,text) from public, anon;
grant execute on function public.barber_create_appointment(uuid[],timestamptz,text,text,text) to authenticated;

create or replace function public.barber_block_period(p_starts_at timestamptz, p_ends_at timestamptz, p_reason text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare barber uuid; block_id uuid;
begin
  barber := public.my_barber_id();
  if barber is null then raise exception 'barbeiro_nao_vinculado'; end if;
  if p_starts_at <= now() or p_ends_at <= p_starts_at or p_ends_at > now() + interval '365 days' then raise exception 'periodo_invalido'; end if;
  if char_length(btrim(coalesce(p_reason,''))) not between 2 and 120 then raise exception 'motivo_invalido'; end if;
  if exists (
    select 1 from public.appointments a
    where a.barber_id=barber and a.status in ('pending','confirmed','in_progress')
      and tstzrange(a.starts_at,a.ends_at,'[)') && tstzrange(p_starts_at,p_ends_at,'[)')
  ) then raise exception 'periodo_com_agendamentos'; end if;
  insert into public.blocked_times(barber_id,starts_at,ends_at,reason,created_by)
    values(barber,p_starts_at,p_ends_at,left(btrim(p_reason),120),auth.uid()) returning id into block_id;
  return block_id;
end $$;
revoke all on function public.barber_block_period(timestamptz,timestamptz,text) from public, anon;
grant execute on function public.barber_block_period(timestamptz,timestamptz,text) to authenticated;
