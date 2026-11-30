-- Perfil do cliente, exclusão solicitada e expurgo de contas inativas.
-- Executar depois de todas as outras migrações, inclusive barber_portal.sql.
create index if not exists appointments_user_status_end_idx
  on public.appointments(user_id, status, ends_at desc)
  where user_id is not null;
create index if not exists profiles_created_at_idx on public.profiles(created_at);
create index if not exists subscribers_lower_email_idx on public.subscribers(lower(email));

create or replace function public.erase_customer_account_data(p_user_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare account_email text;
begin
  if p_user_id is null then return; end if;
  if exists(select 1 from public.admins where user_id=p_user_id)
     or exists(select 1 from public.barber_accounts where user_id=p_user_id) then
    raise exception 'conta_de_funcionario';
  end if;
  select u.email into account_email from auth.users u where u.id=p_user_id;
  if not found then return; end if;

  -- Mantém a agenda do barbeiro e o histórico operacional, removendo dados pessoais.
  update public.appointments
    set status=case when status in ('pending','confirmed','in_progress') then 'cancelled' else status end,
        cancelled_at=case when status in ('pending','confirmed','in_progress') then now() else cancelled_at end,
        user_id=null,
        name='Conta removida',
        phone='0000000000',
        notes=null,
        updated_at=now()
    where user_id=p_user_id;
  if account_email is not null then
    delete from public.subscribers where lower(email)=lower(account_email);
  end if;
  delete from auth.users where id=p_user_id;
end $$;
revoke all on function public.erase_customer_account_data(uuid) from public, anon, authenticated;

create or replace function public.delete_my_account()
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'login_obrigatorio'; end if;
  if exists(select 1 from public.admins where user_id=uid)
     or exists(select 1 from public.barber_accounts where user_id=uid) then
    raise exception 'conta_de_funcionario';
  end if;
  perform public.erase_customer_account_data(uid);
end $$;
revoke all on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;

create or replace function public.purge_inactive_customer_accounts()
returns integer language plpgsql security definer set search_path = '' as $$
declare target record; removed integer := 0;
begin
  for target in
    select u.id
    from auth.users u
    left join public.profiles p on p.id=u.id
    where not exists(select 1 from public.admins ad where ad.user_id=u.id)
      and not exists(select 1 from public.barber_accounts ba where ba.user_id=u.id)
      and u.created_at < now()-interval '30 days'
      and not exists(
        select 1 from public.appointments active
        where active.user_id=u.id
          and active.status in ('pending','confirmed','in_progress')
          and active.ends_at>now()
      )
      and coalesce(
        (select max(a.ends_at) from public.appointments a where a.user_id=u.id and a.status='completed'),
        p.created_at,
        u.created_at
      ) < now()-interval '30 days'
    order by coalesce(p.created_at,u.created_at)
    limit 50
  loop
    perform public.erase_customer_account_data(target.id);
    removed := removed + 1;
  end loop;
  return removed;
end $$;
revoke all on function public.purge_inactive_customer_accounts() from public, anon, authenticated;

do $$
declare j record;
begin
  for j in select jobid from cron.job where jobname='expurgar-contas-inativas-clientes'
  loop perform cron.unschedule(j.jobid); end loop;
end $$;

-- Varre no máximo 50 contas por dia, às 03:30 de Brasília (06:30 UTC).
select cron.schedule(
  'expurgar-contas-inativas-clientes',
  '30 6 * * *',
  $$select public.purge_inactive_customer_accounts()$$
);
