begin;

create table private.trial_payment_policies (
  version text primary key check (char_length(version) between 1 and 80),
  active boolean not null default false,
  amount_krw integer not null check(amount_krw>0),
  refund_copy text not null check(char_length(btrim(refund_copy)) between 1 and 2000),
  deposit_copy text not null check(char_length(btrim(deposit_copy)) between 1 and 2000)
);
create unique index one_trial_payment_policy on private.trial_payment_policies(active) where active;

create table private.trial_lessons (
  id uuid primary key default gen_random_uuid(),
  match_id uuid unique references private.trial_matches(id) on delete set null,
  tutor_id uuid not null,
  starts_at timestamptz not null,
  minutes integer not null check(minutes=40),
  mode text not null check(mode in ('online','in_person')),
  policy_version text not null,
  amount_krw integer not null check(amount_krw>0),
  refund_copy text not null,
  deposit_copy text not null,
  revision integer not null default 1,
  agreed_at timestamptz,
  lesson_completed_at timestamptz,
  lesson_completed_by uuid,
  consult_completed_at timestamptz,
  consult_completed_by uuid,
  cancelled_at timestamptz
);
create index trial_calendar_time on private.trial_lessons(tutor_id,starts_at);

create table private.trial_payments (
  lesson_id uuid primary key references private.trial_lessons(id),
  amount_krw integer not null check(amount_krw>0),
  confirmed_by uuid not null,
  confirmed_at timestamptz not null default now()
);
create table private.trial_payouts (
  lesson_id uuid primary key references private.trial_lessons(id),
  ready_at timestamptz not null default now(),
  amount_krw integer check(amount_krw>0),
  paid_by uuid,
  paid_at timestamptz,
  check ((paid_at is null and paid_by is null and amount_krw is null) or
         (paid_at is not null and paid_by is not null and amount_krw is not null))
);

alter table private.trial_payment_policies enable row level security;
alter table private.trial_lessons enable row level security;
alter table private.trial_payments enable row level security;
alter table private.trial_payouts enable row level security;
revoke all on private.trial_payment_policies,private.trial_lessons,private.trial_payments,private.trial_payouts from public,anon,authenticated;

create function public.public_trial_payment_policy() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('amount',amount_krw,'refund',refund_copy,'version',version)
    from private.trial_payment_policies where active
$$;

create view private.trial_booking_rows as
select l.*, a.name as student_name, m.tutor_name, om.id is not null as assigned,
  p.confirmed_at, s.ready_at, s.paid_at, s.amount_krw as payout_amount,
  case when l.cancelled_at is not null then 'cancelled'
       when l.lesson_completed_at is not null and l.consult_completed_at is not null then 'completed'
       when om.id is null then 'cancelled'
       when p.confirmed_at is not null then 'booked'
       when l.agreed_at is not null then 'payment_pending'
       else 'proposed' end as state
from private.trial_lessons l left join private.trial_matches m on m.id=l.match_id
left join private.student_guests g on g.id=m.guest_id left join public.applications a on a.id=g.application_id
left join private.open_trial_matches om on om.id=m.id
left join private.trial_payments p on p.lesson_id=l.id left join private.trial_payouts s on s.lesson_id=l.id;
revoke all on private.trial_booking_rows from public,anon,authenticated;

create function private.trial_booking_json(l private.trial_booking_rows, audience text) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('id',l.id,'matchId',l.match_id,'tutorId',l.tutor_id,'tutorName',l.tutor_name,
    'studentName',l.student_name,'assigned',l.assigned,'start',l.starts_at,'minutes',l.minutes,'mode',l.mode,
    'revision',l.revision,'status',l.state,'amount',l.amount_krw,'policyVersion',l.policy_version,'refund',l.refund_copy,
    'agreedAt',l.agreed_at,'confirmedAt',l.confirmed_at,'lessonCompletedAt',l.lesson_completed_at,
    'consultCompletedAt',l.consult_completed_at,'readyAt',l.ready_at,'paidAt',l.paid_at,'payoutAmount',l.payout_amount,
    'hasStarted',l.starts_at<=now()) ||
    case when audience='guest' and l.agreed_at is not null then jsonb_build_object('deposit',l.deposit_copy) else '{}'::jsonb end
$$;

create function public.guest_trial_booking(p_token text,p_session_hash text,p_match uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_student_intake(p_token);
  return (select private.trial_booking_json(l,'guest') - 'payoutAmount' - 'paidAt' - 'readyAt'
    from private.trial_booking_rows l join private.open_trial_matches m on m.id=l.match_id
    join private.student_guest_sessions s on s.guest_id=m.guest_id
    where l.match_id=p_match and s.token_hash=p_session_hash and s.expires_at>now());
end $$;

create function public.trial_booking_calendar(p_token text,p_actor uuid,p_admin boolean,p_tutor uuid,p_id uuid,
    p_match uuid,p_from timestamptz,p_to timestamptz) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if p_admin is true then perform private.check_lms_connection(p_token);
  else perform private.check_trial_tutor(p_token); end if;
  if p_actor is null or (p_admin is not true and p_actor is distinct from p_tutor) then raise exception 'Forbidden' using errcode='42501'; end if;
  return (select coalesce(jsonb_agg(private.trial_booking_json(l,case when p_admin then 'admin' else 'tutor' end)
    order by l.starts_at,l.id),'[]'::jsonb)
    from private.trial_booking_rows l where (p_admin and p_tutor is null or l.tutor_id=p_tutor)
    and (p_admin or l.assigned) and (
      (p_id is not null and l.id=p_id) or (p_match is not null and l.match_id=p_match)
      or (p_id is null and p_match is null and p_from is not null and p_to>p_from and p_to-p_from<=interval '45 days'
        and l.starts_at<p_to and l.starts_at>=p_from-interval '3 hours' and l.starts_at+make_interval(mins=>l.minutes)>p_from)));
end $$;

create function private.write_trial_booking(p_match uuid,p_expected integer,p_actor uuid,p_intent text,p_start timestamptz,
    p_minutes integer,p_mode text) returns text
language plpgsql set search_path='' as $$
declare l private.trial_lessons; policy private.trial_payment_policies;
begin
  select * into l from private.trial_lessons where match_id=p_match for update;
  if coalesce(l.revision,0) is distinct from p_expected then return 'changed'; end if;
  if l.cancelled_at is not null then return 'unavailable'; end if;
  if p_intent='propose' then
    if l.agreed_at is not null then return 'locked'; end if;
    if p_start is null or p_start<=now() or p_minutes is distinct from 40
      or p_mode is null or p_mode not in ('online','in_person') then return 'invalid'; end if;
    if l.id is null then
      select * into policy from private.trial_payment_policies where active;
      if not found then return 'policy_required'; end if;
      insert into private.trial_lessons(match_id,tutor_id,starts_at,minutes,mode,policy_version,amount_krw,refund_copy,deposit_copy)
        select m.id,m.tutor_id,p_start,p_minutes,p_mode,policy.version,policy.amount_krw,policy.refund_copy,policy.deposit_copy
        from private.trial_matches m where m.id=p_match;
    else
      update private.trial_lessons set starts_at=p_start,minutes=p_minutes,mode=p_mode,revision=revision+1 where id=l.id;
    end if;
    return 'saved';
  end if;
  if l.id is null then return 'unavailable'; end if;
  if p_intent='agree' and l.agreed_at is null and l.starts_at>now() then
    update private.trial_lessons set agreed_at=now(),revision=revision+1 where id=l.id;
    return 'saved';
  end if;
  if p_intent in ('finish_lesson','finish_consult') then
    if l.starts_at>now() or not exists(select 1 from private.trial_payments where lesson_id=l.id) then return 'unavailable'; end if;
    if (p_intent='finish_lesson' and l.lesson_completed_at is not null) or
       (p_intent='finish_consult' and l.consult_completed_at is not null) then return 'changed'; end if;
    update private.trial_lessons set revision=revision+1,
      lesson_completed_at=case when p_intent='finish_lesson' then now() else lesson_completed_at end,
      lesson_completed_by=case when p_intent='finish_lesson' then p_actor else lesson_completed_by end,
      consult_completed_at=case when p_intent='finish_consult' then now() else consult_completed_at end,
      consult_completed_by=case when p_intent='finish_consult' then p_actor else consult_completed_by end
      where id=l.id returning * into l;
    if l.lesson_completed_at is not null and l.consult_completed_at is not null then
      insert into private.trial_payouts(lesson_id) values(l.id) on conflict do nothing;
    end if;
    return 'saved';
  end if;
  return 'unavailable';
end $$;

create function public.guest_trial_agree(p_token text,p_session_hash text,p_match uuid,p_expected integer) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform private.check_student_intake(p_token);
  perform 1 from private.trial_matches m join private.student_guest_sessions s on s.guest_id=m.guest_id
    where m.id=p_match and s.token_hash=p_session_hash and s.expires_at>now() for update of m;
  if not found or not exists(select 1 from private.open_trial_matches m join private.student_guest_sessions s on s.guest_id=m.guest_id
    where m.id=p_match and s.token_hash=p_session_hash and s.expires_at>now()) then return 'unavailable'; end if;
  return private.write_trial_booking(p_match,p_expected,null,'agree',null,null,null);
end $$;

create function public.tutor_trial_book(p_token text,p_tutor uuid,p_match uuid,p_expected integer,p_intent text,
    p_start timestamptz,p_minutes integer,p_mode text) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform private.check_trial_tutor(p_token);
  if p_intent is null or p_intent not in ('propose','finish_lesson','finish_consult') then return 'unavailable'; end if;
  perform 1 from private.trial_matches where id=p_match and tutor_id=p_tutor for update;
  if not found or not exists(select 1 from private.open_trial_matches where id=p_match and tutor_id=p_tutor) then return 'unavailable'; end if;
  return private.write_trial_booking(p_match,p_expected,p_tutor,p_intent,p_start,p_minutes,p_mode);
end $$;

create function public.lms_trial_book(p_token text,p_actor uuid,p_id uuid,p_expected integer,p_intent text,
    p_start timestamptz,p_minutes integer,p_mode text,p_amount integer) returns text
language plpgsql security definer set search_path='' as $$
declare l private.trial_lessons;
begin
  perform private.check_lms_connection(p_token);
  if p_actor is null then return 'unavailable'; end if;
  if p_intent in ('confirm_deposit','pay_tutor') then
    select * into l from private.trial_lessons where id=p_id for update;
    if not found or l.revision is distinct from p_expected then return 'changed'; end if;
    if p_intent='confirm_deposit' then
      if l.agreed_at is null or exists(select 1 from private.trial_payments where lesson_id=l.id) then return 'unavailable'; end if;
      if p_amount is distinct from l.amount_krw then return 'amount_mismatch'; end if;
      insert into private.trial_payments(lesson_id,amount_krw,confirmed_by) values(l.id,p_amount,p_actor);
    else
      if p_amount is null or p_amount<=0 then return 'invalid'; end if;
      update private.trial_payouts set amount_krw=p_amount,paid_at=now(),paid_by=p_actor where lesson_id=l.id and paid_at is null;
      if not found then return 'unavailable'; end if;
    end if;
    update private.trial_lessons set revision=revision+1 where id=l.id;
    return 'saved';
  end if;
  if p_intent is distinct from 'propose' then return 'unavailable'; end if;
  select * into l from private.trial_lessons where id=p_id;
  perform 1 from private.trial_matches where id=l.match_id for update;
  if not found or not exists(select 1 from private.open_trial_matches where id=l.match_id) then return 'unavailable'; end if;
  return private.write_trial_booking(l.match_id,p_expected,p_actor,p_intent,p_start,p_minutes,p_mode);
end $$;

create function private.guard_trial_booking_close() returns trigger
language plpgsql security definer set search_path='' as $$
declare l private.trial_lessons;
begin
  select * into l from private.trial_lessons where match_id=old.id for update;
  if not found then return new; end if;
  if l.agreed_at is null then
    update private.trial_lessons set cancelled_at=now(),revision=revision+1 where id=l.id;
  elsif l.lesson_completed_at is null or l.consult_completed_at is null then
    if exists(select 1 from private.open_trial_matches where id=old.id) then
      raise exception 'Trial booking requires payment review' using errcode='23514';
    end if;
    update private.trial_lessons set cancelled_at=now(),revision=revision+1 where id=l.id;
  end if;
  return new;
end $$;
create trigger guard_trial_booking_close before update of closed_at on private.trial_matches
  for each row when(old.closed_at is null and new.closed_at is not null) execute function private.guard_trial_booking_close();

-- A guest can request a change through the existing chat RPC only before the scheduled start.
create function private.check_trial_change_deadline() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if exists(select 1 from private.trial_lessons where match_id=new.match_id and cancelled_at is null and starts_at<=now()) then
    raise exception 'Trial change window closed' using errcode='PT409', detail='trial_change_closed';
  end if;
  return new;
end $$;
create trigger check_trial_change_deadline before insert on private.trial_change_requests
  for each row execute function private.check_trial_change_deadline();

revoke execute on function private.trial_booking_json(private.trial_booking_rows,text),private.write_trial_booking(uuid,integer,uuid,text,timestamptz,integer,text),
  private.guard_trial_booking_close(),private.check_trial_change_deadline() from public,anon,authenticated;
revoke execute on function public.public_trial_payment_policy(), public.guest_trial_booking(text,text,uuid),public.guest_trial_agree(text,text,uuid,integer),
  public.trial_booking_calendar(text,uuid,boolean,uuid,uuid,uuid,timestamptz,timestamptz),
  public.tutor_trial_book(text,uuid,uuid,integer,text,timestamptz,integer,text),
  public.lms_trial_book(text,uuid,uuid,integer,text,timestamptz,integer,text,integer) from public;
grant execute on function public.public_trial_payment_policy(), public.guest_trial_booking(text,text,uuid),public.guest_trial_agree(text,text,uuid,integer),
  public.trial_booking_calendar(text,uuid,boolean,uuid,uuid,uuid,timestamptz,timestamptz),
  public.tutor_trial_book(text,uuid,uuid,integer,text,timestamptz,integer,text),
  public.lms_trial_book(text,uuid,uuid,integer,text,timestamptz,integer,text,integer) to anon,authenticated;

commit;
