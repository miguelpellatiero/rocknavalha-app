-- Executar por último, depois das demais migrações de 20261130.
-- Cancelamentos ficam disponíveis por sete dias. Agendamentos antigos
-- (independente do status) são eliminados 90 dias após o horário final.
create index if not exists appointments_cancelled_at_idx
  on public.appointments (cancelled_at)
  where status = 'cancelled';

-- Corrige cancelamentos antigos que ainda não tinham data de cancelamento.
update public.appointments
set cancelled_at = coalesce(updated_at, created_at, now())
where status = 'cancelled' and cancelled_at is null;

-- Alterar um cancelamento já existente não reinicia seu prazo de retenção.
create or replace function public.admin_set_appointment_status(p_appointment uuid,p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  if p_status not in ('pending','confirmed','in_progress','completed','cancelled','no_show') then raise exception 'status_invalido'; end if;
  select * into a from public.appointments where id=p_appointment for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  update public.appointments
    set status=p_status,
        cancelled_at=case when p_status='cancelled' then coalesce(cancelled_at,now()) else null end,
        updated_at=now()
    where id=a.id;
  if a.status<>p_status then
    insert into public.appointment_history(appointment_id,actor_id,action,details)
      values(a.id,auth.uid(),'status_changed',jsonb_build_object('from',a.status,'to',p_status));
  end if;
end $$;

do $$
declare j record;
begin
  for j in select jobid from cron.job
    where jobname in ('limpar-agendamentos', 'limpar-agendamentos-retidos', 'limpar-historico-cron')
  loop
    perform cron.unschedule(j.jobid);
  end loop;
end $$;

-- Executa diariamente às 03:00 no horário de Brasília (06:00 UTC).
select cron.schedule(
  'limpar-agendamentos-retidos',
  '0 6 * * *',
  $$delete from public.appointments
    where (status = 'cancelled' and cancelled_at < now() - interval '7 days')
       or ends_at < now() - interval '90 days'$$
);

-- O próprio histórico de execuções do pg_cron também cresce; mantenha só 7 dias.
select cron.schedule(
  'limpar-historico-cron',
  '5 6 * * *',
  $$delete from cron.job_run_details where end_time < now() - interval '7 days'$$
);
