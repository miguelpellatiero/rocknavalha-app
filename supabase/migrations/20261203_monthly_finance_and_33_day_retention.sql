-- Controle financeiro por atendimento, relatórios mensais agregados e retenção de 33 dias.
-- Executar depois de todas as migrações anteriores.

create table if not exists public.appointment_financials (
  appointment_id uuid primary key references public.appointments(id) on delete cascade,
  barber_id uuid references public.barbers(id) on delete set null,
  barber_name text not null,
  amount_cents bigint not null check (amount_cents between 0 and 1000000000),
  payment_method text not null check (payment_method in ('pix','cash','credit','debit','transfer','mixed','other','no_charge')),
  completion_notes text check (completion_notes is null or char_length(completion_notes) <= 500),
  completed_at timestamptz not null default now(),
  created_by uuid references auth.users(id) on delete set null
);
create index if not exists appointment_financials_completed_at_idx
  on public.appointment_financials(completed_at);
create index if not exists appointments_ends_at_retention_idx
  on public.appointments(ends_at) where status <> 'cancelled';
alter table public.appointment_financials enable row level security;
drop policy if exists "employees read appointment financials" on public.appointment_financials;
create policy "employees read appointment financials"
  on public.appointment_financials for select to authenticated
  using (public.is_admin() or barber_id = public.my_barber_id());
revoke all on public.appointment_financials from public, anon, authenticated;
grant select on public.appointment_financials to authenticated;

create table if not exists public.monthly_reports (
  month_start date primary key,
  completed_appointments integer not null default 0,
  service_count integer not null default 0,
  revenue_cents bigint not null default 0,
  missing_payment_count integer not null default 0,
  barber_summary jsonb not null default '[]'::jsonb,
  service_summary jsonb not null default '[]'::jsonb,
  payment_summary jsonb not null default '[]'::jsonb,
  saved_at timestamptz not null default now(),
  saved_by uuid references auth.users(id) on delete set null
);
alter table public.monthly_reports enable row level security;
drop policy if exists "admins read monthly reports" on public.monthly_reports;
create policy "admins read monthly reports" on public.monthly_reports
  for select to authenticated using (public.is_admin());
revoke all on public.monthly_reports from public, anon, authenticated;
grant select on public.monthly_reports to authenticated;

-- As gravações financeiras só podem ocorrer junto com a conclusão autorizada.
create or replace function public._record_appointment_completion(
  p_appointment uuid,
  p_amount_cents bigint,
  p_payment_method text,
  p_notes text,
  p_barber_only boolean
) returns void language plpgsql security definer set search_path = '' as $$
declare
  a public.appointments%rowtype;
  current_barber_id uuid;
  barber_label text;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  if p_barber_only then
    current_barber_id := public.my_barber_id();
    if current_barber_id is null then raise exception 'barbeiro_nao_vinculado'; end if;
  elsif not public.is_admin() then
    raise exception 'permissao_negada';
  end if;
  if p_amount_cents is null or p_amount_cents not between 0 and 1000000000 then
    raise exception 'valor_pago_invalido';
  end if;
  if p_payment_method is null or p_payment_method not in ('pix','cash','credit','debit','transfer','mixed','other','no_charge') then
    raise exception 'forma_pagamento_invalida';
  end if;
  if char_length(coalesce(p_notes,'')) > 500 then raise exception 'observacao_muito_longa'; end if;

  if p_barber_only then
    select * into a from public.appointments
      where id = p_appointment and public.appointments.barber_id = current_barber_id
      for update;
  else
    select * into a from public.appointments where id = p_appointment for update;
  end if;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.starts_at > now() then raise exception 'agendamento_ainda_nao_iniciado'; end if;
  if a.status not in ('pending','confirmed','in_progress','completed') then
    raise exception 'status_nao_pode_ser_concluido';
  end if;
  if exists(select 1 from public.appointment_financials f where f.appointment_id = a.id) then
    raise exception 'pagamento_ja_registrado';
  end if;

  select b.name into barber_label from public.barbers b where b.id = a.barber_id;
  update public.appointments set status='completed', updated_at=now() where id=a.id;
  insert into public.appointment_financials(
    appointment_id, barber_id, barber_name, amount_cents, payment_method,
    completion_notes, completed_at, created_by
  ) values (
    a.id, a.barber_id, coalesce(barber_label,'Barbeiro removido'), p_amount_cents,
    p_payment_method, nullif(btrim(coalesce(p_notes,'')),''), now(), auth.uid()
  );
  -- O historico pode ser consultado pelo cliente; valores ficam somente na tabela financeira protegida.
  insert into public.appointment_history(appointment_id,actor_id,action,details)
  values(a.id,auth.uid(),'appointment_completed',jsonb_build_object(
    'has_notes',nullif(btrim(coalesce(p_notes,'')),'') is not null
  ));
end;
$$;
revoke all on function public._record_appointment_completion(uuid,bigint,text,text,boolean) from public, anon, authenticated;

create or replace function public.barber_complete_appointment(
  p_appointment uuid, p_amount_cents bigint, p_payment_method text, p_notes text default null
) returns void language sql security definer set search_path = '' as $$
  select public._record_appointment_completion(p_appointment,p_amount_cents,p_payment_method,p_notes,true)
$$;
create or replace function public.admin_complete_appointment(
  p_appointment uuid, p_amount_cents bigint, p_payment_method text, p_notes text default null
) returns void language sql security definer set search_path = '' as $$
  select public._record_appointment_completion(p_appointment,p_amount_cents,p_payment_method,p_notes,false)
$$;
revoke all on function public.barber_complete_appointment(uuid,bigint,text,text) from public, anon;
revoke all on function public.admin_complete_appointment(uuid,bigint,text,text) from public, anon;
grant execute on function public.barber_complete_appointment(uuid,bigint,text,text) to authenticated;
grant execute on function public.admin_complete_appointment(uuid,bigint,text,text) to authenticated;

-- Impede que a troca simples de status pule o registro de valor e forma de pagamento.
create or replace function public.barber_set_appointment_status(p_appointment uuid, p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype; barber uuid;
begin
  barber := public.my_barber_id();
  if barber is null then raise exception 'barbeiro_nao_vinculado'; end if;
  if p_status not in ('pending','confirmed','in_progress','completed','cancelled','no_show') then raise exception 'status_invalido'; end if;
  if p_status = 'completed' then raise exception 'finalizacao_financeira_obrigatoria'; end if;
  select * into a from public.appointments where id=p_appointment and barber_id=barber for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.status='completed' then raise exception 'corte_concluido_nao_pode_ser_alterado'; end if;
  update public.appointments set status=p_status,
    cancelled_at=case when p_status='cancelled' then coalesce(cancelled_at,now()) else null end,
    updated_at=now() where id=a.id;
  if a.status<>p_status then
    insert into public.appointment_history(appointment_id,actor_id,action,details)
    values(a.id,auth.uid(),'status_changed',jsonb_build_object('from',a.status,'to',p_status));
  end if;
end;
$$;
revoke all on function public.barber_set_appointment_status(uuid,text) from public, anon;
grant execute on function public.barber_set_appointment_status(uuid,text) to authenticated;

create or replace function public.admin_set_appointment_status(p_appointment uuid,p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  if p_status not in ('pending','confirmed','in_progress','completed','cancelled','no_show') then raise exception 'status_invalido'; end if;
  if p_status='completed' then raise exception 'finalizacao_financeira_obrigatoria'; end if;
  select * into a from public.appointments where id=p_appointment for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.status='completed' then raise exception 'corte_concluido_nao_pode_ser_alterado'; end if;
  update public.appointments set status=p_status,
    cancelled_at=case when p_status='cancelled' then coalesce(cancelled_at,now()) else null end,
    updated_at=now() where id=a.id;
  if a.status<>p_status then
    insert into public.appointment_history(appointment_id,actor_id,action,details)
    values(a.id,auth.uid(),'status_changed',jsonb_build_object('from',a.status,'to',p_status));
  end if;
end;
$$;
revoke all on function public.admin_set_appointment_status(uuid,text) from public, anon;
grant execute on function public.admin_set_appointment_status(uuid,text) to authenticated;

-- Agregação sem dados de clientes; as cópias mensais permanecem após apagar os atendimentos.
create or replace function public._admin_monthly_metrics(p_month date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  month_start date;
  next_month date;
  start_at timestamptz;
  end_at timestamptz;
  completed_count integer;
  service_count integer;
  revenue_cents bigint;
  missing_count integer;
  latest_update timestamptz;
  barber_rows jsonb;
  service_rows jsonb;
  payment_rows jsonb;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  if p_month is null or p_month <> date_trunc('month',p_month)::date then raise exception 'mes_invalido'; end if;
  if p_month > date_trunc('month',now() at time zone 'America/Sao_Paulo')::date then raise exception 'mes_futuro'; end if;
  month_start := p_month;
  next_month := (p_month + interval '1 month')::date;
  start_at := month_start::timestamp at time zone 'America/Sao_Paulo';
  end_at := next_month::timestamp at time zone 'America/Sao_Paulo';

  select count(*)::integer,
         count(*) filter(where f.appointment_id is null)::integer,
         coalesce(sum(f.amount_cents),0)::bigint,
         max(a.updated_at)
    into completed_count,missing_count,revenue_cents,latest_update
  from public.appointments a
  left join public.appointment_financials f on f.appointment_id=a.id
  where a.status='completed' and a.starts_at>=start_at and a.starts_at<end_at;

  with completed as (
    select a.id,a.service_name,a.price_cents
    from public.appointments a
    where a.status='completed' and a.starts_at>=start_at and a.starts_at<end_at
  ), service_rows as (
    select aps.service_name,aps.price_cents
    from completed c join public.appointment_services aps on aps.appointment_id=c.id
    union all
    select c.service_name,c.price_cents from completed c
    where not exists(select 1 from public.appointment_services aps where aps.appointment_id=c.id)
  )
  select count(*)::integer into service_count from service_rows;

  with completed as (
    select a.id,a.barber_id,a.starts_at
    from public.appointments a
    where a.status='completed' and a.starts_at>=start_at and a.starts_at<end_at
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'barber_name',x.barber_name,'completed_appointments',x.completed_appointments,
      'revenue_cents',x.revenue_cents,'missing_payment_count',x.missing_payment_count
    ) order by x.completed_appointments desc,x.barber_name),'[]'::jsonb)
    into barber_rows
  from (
    select coalesce(f.barber_name,b.name,'Barbeiro removido') as barber_name,
      count(*)::integer as completed_appointments,
      coalesce(sum(f.amount_cents),0)::bigint as revenue_cents,
      count(*) filter(where f.appointment_id is null)::integer as missing_payment_count
    from completed c
    left join public.appointment_financials f on f.appointment_id=c.id
    left join public.barbers b on b.id=c.barber_id
    group by coalesce(f.barber_name,b.name,'Barbeiro removido')
  ) x;

  with completed as (
    select a.id,a.service_name,a.price_cents,a.starts_at
    from public.appointments a
    where a.status='completed' and a.starts_at>=start_at and a.starts_at<end_at
  ), service_rows as (
    select aps.service_name,aps.price_cents
    from completed c join public.appointment_services aps on aps.appointment_id=c.id
    union all
    select c.service_name,c.price_cents from completed c
    where not exists(select 1 from public.appointment_services aps where aps.appointment_id=c.id)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'service_name',x.service_name,'quantity',x.quantity,'listed_total_cents',x.listed_total_cents
    ) order by x.quantity desc,x.service_name),'[]'::jsonb)
    into service_rows
  from (
    select s.service_name,count(*)::integer as quantity,coalesce(sum(s.price_cents),0)::bigint as listed_total_cents
    from service_rows s group by s.service_name
  ) x;

  with completed as (
    select a.id,a.starts_at
    from public.appointments a
    where a.status='completed' and a.starts_at>=start_at and a.starts_at<end_at
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'payment_method',x.payment_method,'count',x.payment_count,'amount_cents',x.amount_cents
    ) order by x.amount_cents desc),'[]'::jsonb)
    into payment_rows
  from (
    select f.payment_method,count(*)::integer as payment_count,coalesce(sum(f.amount_cents),0)::bigint as amount_cents
    from completed c join public.appointment_financials f on f.appointment_id=c.id
    group by f.payment_method
  ) x;

  return jsonb_build_object(
    'month_start',month_start,'completed_appointments',completed_count,
    'service_count',service_count,'revenue_cents',revenue_cents,
    'missing_payment_count',missing_count,'latest_update',latest_update,'barbers',barber_rows,
    'services',service_rows,'payments',payment_rows
  );
end;
$$;
revoke all on function public._admin_monthly_metrics(date) from public, anon, authenticated;

create or replace function public.admin_monthly_dashboard(p_month date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  metrics jsonb;
  saved jsonb;
  expiring_count integer;
  expires_at timestamptz;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  metrics := public._admin_monthly_metrics(p_month);
  select to_jsonb(r) into saved from public.monthly_reports r where r.month_start=p_month;
  select count(*)::integer,min(x.expires_at) into expiring_count,expires_at
  from (
    select case when a.status='cancelled' then a.cancelled_at+interval '7 days'
      else coalesce(f.completed_at,a.ends_at)+interval '33 days' end as expires_at
    from public.appointments a
    left join public.appointment_financials f on f.appointment_id=a.id
  ) x where x.expires_at <= now()+interval '7 days';
  return jsonb_build_object('live',metrics,'saved',saved,'expiring_count',coalesce(expiring_count,0),'earliest_expiry',expires_at,
    'changes_since_save',coalesce((saved->>'saved_at') is not null and (metrics->>'latest_update') is not null and (metrics->>'latest_update')::timestamptz>(saved->>'saved_at')::timestamptz,false));
end;
$$;
create or replace function public.admin_save_monthly_report(p_month date)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  metrics jsonb;
  saved public.monthly_reports%rowtype;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  metrics := public._admin_monthly_metrics(p_month);
  select * into saved from public.monthly_reports where month_start=p_month for update;
  if saved.month_start is not null
     and saved.completed_appointments>(metrics->>'completed_appointments')::integer then
    return jsonb_build_object('preserved',true,'report',to_jsonb(saved));
  end if;
  insert into public.monthly_reports(
    month_start,completed_appointments,service_count,revenue_cents,missing_payment_count,
    barber_summary,service_summary,payment_summary,saved_at,saved_by
  ) values (
    p_month,(metrics->>'completed_appointments')::integer,(metrics->>'service_count')::integer,
    (metrics->>'revenue_cents')::bigint,(metrics->>'missing_payment_count')::integer,
    metrics->'barbers',metrics->'services',metrics->'payments',now(),auth.uid()
  ) on conflict(month_start) do update set
    completed_appointments=excluded.completed_appointments,service_count=excluded.service_count,
    revenue_cents=excluded.revenue_cents,missing_payment_count=excluded.missing_payment_count,
    barber_summary=excluded.barber_summary,service_summary=excluded.service_summary,
    payment_summary=excluded.payment_summary,saved_at=excluded.saved_at,saved_by=excluded.saved_by
  returning * into saved;
  return jsonb_build_object('preserved',false,'report',to_jsonb(saved));
end;
$$;
revoke all on function public.admin_monthly_dashboard(date) from public, anon;
revoke all on function public.admin_save_monthly_report(date) from public, anon;
grant execute on function public.admin_monthly_dashboard(date) to authenticated;
grant execute on function public.admin_save_monthly_report(date) to authenticated;

create or replace function public.purge_agenda_after_33_days()
returns integer language plpgsql security definer set search_path = '' as $$
declare deleted_count integer;
begin
  with expired as (
    select a.id
    from public.appointments a
    left join public.appointment_financials f on f.appointment_id=a.id
    where (a.status='cancelled' and a.cancelled_at < now()-interval '7 days')
       or (a.status<>'cancelled' and coalesce(f.completed_at,a.ends_at) < now()-interval '33 days')
    order by coalesce(f.completed_at,a.ends_at)
    limit 250
  )
  delete from public.appointments a using expired e where a.id=e.id;
  get diagnostics deleted_count = row_count;
  return deleted_count;
end;
$$;
revoke all on function public.purge_agenda_after_33_days() from public, anon, authenticated, service_role;

do $$
declare j record;
begin
  for j in select jobid from cron.job
    where jobname in ('limpar-agendamentos','limpar-agendamentos-retidos','expurgar-dados-agenda-33-dias')
  loop perform cron.unschedule(j.jobid); end loop;
end $$;
select cron.schedule(
  'expurgar-dados-agenda-33-dias',
  '20 6 * * *',
  $$select public.purge_agenda_after_33_days()$$
);
