-- Registra o aceite explicito do aviso de privacidade sem misturar com marketing.
create table if not exists public.privacy_notice_acknowledgements (
  user_id uuid not null references auth.users(id) on delete cascade,
  notice_version text not null,
  accepted_at timestamptz not null default now(),
  primary key (user_id, notice_version)
);
alter table public.privacy_notice_acknowledgements enable row level security;
drop policy if exists "user reads own privacy acknowledgements" on public.privacy_notice_acknowledgements;
create policy "user reads own privacy acknowledgements"
  on public.privacy_notice_acknowledgements for select to authenticated
  using (user_id = (select auth.uid()));
revoke all on public.privacy_notice_acknowledgements from public, anon;
grant select on public.privacy_notice_acknowledgements to authenticated;

create or replace function public.acknowledge_privacy_notice()
returns void language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid();
begin
  if uid is null then raise exception 'authentication_required'; end if;
  insert into public.privacy_notice_acknowledgements(user_id, notice_version)
  values(uid, '2026-11-30')
  on conflict (user_id, notice_version) do nothing;
end;
$$;
revoke all on function public.acknowledge_privacy_notice() from public, anon;
grant execute on function public.acknowledge_privacy_notice() to authenticated;
