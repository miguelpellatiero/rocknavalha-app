-- Somente o cliente titular pode cancelar; o prazo minimo e de tres horas.
create or replace function public.cancel_my_appointment(p_appointment uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype;
begin
  if auth.uid() is null then raise exception 'login_obrigatorio'; end if;
  select * into a from public.appointments
    where id = p_appointment and user_id = auth.uid() for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.status not in ('pending','confirmed') or a.starts_at <= now() + interval '3 hours' then
    raise exception 'prazo_cancelamento_encerrado';
  end if;
  update public.appointments
    set status='cancelled', cancelled_at=now(), updated_at=now()
    where id=a.id;
  insert into public.appointment_history(appointment_id,actor_id,action,details)
    values(a.id,auth.uid(),'cancelled',jsonb_build_object('previous_status',a.status));
end;
$$;
revoke all on function public.cancel_my_appointment(uuid) from public, anon;
grant execute on function public.cancel_my_appointment(uuid) to authenticated;

-- Barbeiros nao cancelam, reativam ou alteram agendamentos ja cancelados pelo cliente.
create or replace function public.barber_set_appointment_status(p_appointment uuid, p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype; barber uuid;
begin
  barber := public.my_barber_id();
  if barber is null then raise exception 'barbeiro_nao_vinculado'; end if;
  if p_status = 'cancelled' then raise exception 'somente_cliente_pode_cancelar'; end if;
  if p_status not in ('pending','confirmed','in_progress','completed','no_show') then
    raise exception 'status_invalido';
  end if;
  if p_status = 'completed' then raise exception 'finalizacao_financeira_obrigatoria'; end if;
  select * into a from public.appointments
    where id=p_appointment and barber_id=barber for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.status='cancelled' then raise exception 'agendamento_cancelado_nao_pode_ser_alterado'; end if;
  if a.status='completed' then raise exception 'corte_concluido_nao_pode_ser_alterado'; end if;
  update public.appointments set status=p_status, cancelled_at=null, updated_at=now()
    where id=a.id;
  if a.status<>p_status then
    insert into public.appointment_history(appointment_id,actor_id,action,details)
      values(a.id,auth.uid(),'status_changed',jsonb_build_object('from',a.status,'to',p_status));
  end if;
end;
$$;
revoke all on function public.barber_set_appointment_status(uuid,text) from public, anon;
grant execute on function public.barber_set_appointment_status(uuid,text) to authenticated;

-- Administradores tambem nao cancelam nem reativam cancelamentos de clientes.
create or replace function public.admin_set_appointment_status(p_appointment uuid,p_status text)
returns void language plpgsql security definer set search_path = '' as $$
declare a public.appointments%rowtype;
begin
  if not public.is_admin() then raise exception 'permissao_negada'; end if;
  if p_status = 'cancelled' then raise exception 'somente_cliente_pode_cancelar'; end if;
  if p_status not in ('pending','confirmed','in_progress','no_show') then
    raise exception 'status_invalido';
  end if;
  select * into a from public.appointments where id=p_appointment for update;
  if a.id is null then raise exception 'agendamento_nao_encontrado'; end if;
  if a.status='cancelled' then raise exception 'agendamento_cancelado_nao_pode_ser_alterado'; end if;
  if a.status='completed' then raise exception 'corte_concluido_nao_pode_ser_alterado'; end if;
  update public.appointments set status=p_status, cancelled_at=null, updated_at=now()
    where id=a.id;
  if a.status<>p_status then
    insert into public.appointment_history(appointment_id,actor_id,action,details)
      values(a.id,auth.uid(),'status_changed',jsonb_build_object('from',a.status,'to',p_status));
  end if;
end;
$$;
revoke all on function public.admin_set_appointment_status(uuid,text) from public, anon;
grant execute on function public.admin_set_appointment_status(uuid,text) to authenticated;
