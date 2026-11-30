-- Limita cada cliente a uma reserva ativa por vez, inclusive em chamadas simultaneas.
-- Servicos adicionais podem continuar agrupados na mesma reserva.
create or replace function public.enforce_one_active_appointment_per_customer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.user_id is null or new.status not in ('pending','confirmed','in_progress') then
    return new;
  end if;

  -- Serializa reservas da mesma conta antes da verificacao de conflito.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(new.user_id::text, 0)
  );

  if exists (
    select 1
    from public.appointments a
    where a.user_id = new.user_id
      and a.status in ('pending','confirmed','in_progress')
      and a.id is distinct from new.id
  ) then
    raise exception using
      errcode = 'P0001',
      message = 'agendamento_ativo_existente';
  end if;

  return new;
end;
$$;

drop trigger if exists appointments_one_active_per_customer on public.appointments;
create trigger appointments_one_active_per_customer
before insert or update of user_id, status on public.appointments
for each row execute function public.enforce_one_active_appointment_per_customer();

revoke all on function public.enforce_one_active_appointment_per_customer() from public, anon, authenticated;
