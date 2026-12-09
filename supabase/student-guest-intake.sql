begin;

alter table public.applications add column if not exists availability jsonb;

create table private.student_intake_settings (
  singleton boolean primary key default true check(singleton),
  require_verified boolean not null default false,
  guest_retention_days integer check(guest_retention_days between 1 and 365),
  trial_resume_days integer check(trial_resume_days between 1 and 365),
  check(trial_resume_days <= guest_retention_days)
);
insert into private.student_intake_settings(singleton) values(true);
create table private.student_intake_connection (
  singleton boolean primary key default true check(singleton),
  token_hash text not null check(token_hash ~ '^[0-9a-f]{64}$')
);
create table private.student_guests (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null unique references public.applications(id) on delete cascade,
  phone_hash text not null unique check(phone_hash ~ '^[0-9a-f]{64}$'),
  identity_hash text not null check(identity_hash ~ '^[0-9a-f]{64}$'),
  verified_at timestamptz not null,
  verification_mode text not null check(verification_mode in ('development','provider')),
  invite_hash text unique,
  student_code_hash text,
  invite_created_at timestamptz not null,
  invite_expires_at timestamptz not null,
  invite_sent_at timestamptz,
  join_attempts integer not null default 0,
  joined_at timestamptz,
  status text not null default 'matching' check(status in ('matching','trial_complete','withdraw_requested','deletion_requested')),
  request_at timestamptz,
  trial_completed_at timestamptz,
  resume_until timestamptz,
  resumed_at timestamptz,
  expires_at timestamptz not null,
  matching_changes_used integer not null default 0 check(matching_changes_used>=0),
  guardian_reviewed_at timestamptz,
  revision integer not null default 0
);
create table private.student_phone_challenges (
  id uuid primary key,
  phone_hash text not null check(phone_hash ~ '^[0-9a-f]{64}$'),
  proof_hash text not null check(proof_hash ~ '^[0-9a-f]{64}$'),
  code_hash text not null check(code_hash ~ '^[0-9a-f]{64}$'),
  mode text not null check(mode in ('development','provider')),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default now()+interval '10 minutes',
  attempts integer not null default 0,
  verified_at timestamptz,
  operation_id uuid,
  guest_id uuid references private.student_guests(id) on delete cascade
);
create index student_challenges_phone_idx on private.student_phone_challenges(phone_hash,created_at desc);
create index student_challenges_created_idx on private.student_phone_challenges(created_at);
create table private.student_guest_sessions (
  token_hash text primary key check(token_hash ~ '^[0-9a-f]{64}$'),
  guest_id uuid not null unique references private.student_guests(id) on delete cascade,
  expires_at timestamptz not null
);

alter table private.student_intake_settings enable row level security;
alter table private.student_intake_connection enable row level security;
alter table private.student_guests enable row level security;
alter table private.student_phone_challenges enable row level security;
alter table private.student_guest_sessions enable row level security;
revoke all on private.student_intake_settings,private.student_intake_connection,private.student_guests,private.student_phone_challenges,private.student_guest_sessions from public,anon,authenticated;

create function private.check_student_intake(p_token text) returns void
language plpgsql stable security definer set search_path='' as $$
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' or not exists (
    select 1 from private.student_intake_connection where token_hash=encode(sha256(convert_to(p_token,'UTF8')),'hex')
  ) then raise exception 'Invalid intake capability' using errcode='28000'; end if;
end $$;

-- Leave legacy inserts available until the operator switches the application form and enables enforcement.
create function private.student_verified_intake_required() returns boolean
language sql stable security definer set search_path='' as $$
  select coalesce((select require_verified from private.student_intake_settings),false)
$$;
drop policy if exists "누구나 신청 가능" on public.applications;
create policy "누구나 신청 가능" on public.applications for insert to anon,authenticated
  with check (availability is null and (kind not in ('trial','consult') or not private.student_verified_intake_required()));

create function private.valid_student_availability(p_slots jsonb) returns boolean
language plpgsql immutable set search_path='' as $$
begin
  if jsonb_typeof(p_slots) is distinct from 'array' then return false; end if;
  return jsonb_array_length(p_slots) between 1 and 7 and not exists (
    select 1 from jsonb_array_elements(p_slots) s where jsonb_typeof(s) is distinct from 'object'
      or jsonb_typeof(s->'day') is distinct from 'number' or coalesce(s->>'day','') !~ '^[1-7]$'
      or coalesce(s->>'start','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
      or coalesce(s->>'end','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or s->>'start' >= s->>'end'
      or (s - 'day' - 'start' - 'end') <> '{}'::jsonb
  ) and not exists(select 1 from jsonb_array_elements(p_slots) s group by s->>'day' having count(*)>1);
end $$;
alter table public.applications add constraint applications_guest_availability check(availability is null or private.valid_student_availability(availability));

create function public.guest_phone_start(p_token text,p_id uuid,p_phone_hash text,p_proof_hash text,p_code_hash text,p_mode text)
returns text language plpgsql security definer set search_path='' as $$
begin
  perform private.check_student_intake(p_token);
  if not exists(select 1 from private.student_intake_settings where guest_retention_days is not null and trial_resume_days is not null) then return 'not_configured'; end if;
  perform pg_advisory_xact_lock(hashtextextended('student_phone_challenges',0));
  if (select count(*) from private.student_phone_challenges where phone_hash=p_phone_hash and created_at>now()-interval '1 hour')>=5
    or (select count(*) from private.student_phone_challenges where created_at>now()-interval '1 hour')>=150 then return 'limited'; end if;
  delete from private.student_phone_challenges where created_at<now()-interval '1 day';
  insert into private.student_phone_challenges(id,phone_hash,proof_hash,code_hash,mode) values(p_id,p_phone_hash,p_proof_hash,p_code_hash,p_mode);
  return 'created';
end $$;

create function public.guest_phone_verify(p_token text,p_id uuid,p_proof_hash text,p_code_hash text)
returns text language plpgsql security definer set search_path='' as $$
declare c private.student_phone_challenges;
begin
  perform private.check_student_intake(p_token);
  select * into c from private.student_phone_challenges where id=p_id and proof_hash=p_proof_hash for update;
  if not found or c.expires_at<=now() or c.attempts>=5 then return 'expired'; end if;
  if c.code_hash is distinct from p_code_hash then
    update private.student_phone_challenges set attempts=attempts+1 where id=c.id;
    return 'invalid';
  end if;
  update private.student_phone_challenges set verified_at=coalesce(verified_at,now()) where id=c.id;
  return 'verified';
end $$;

create function public.guest_intake_submit(p_token text,p_id uuid,p_proof_hash text,p_phone_hash text,p_identity_hash text,
  p_operation uuid,p_application jsonb,p_invite_hash text,p_student_hash text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c private.student_phone_challenges; g private.student_guests; a_id uuid; retention integer; prior_ids uuid[]; r jsonb:=p_application;
begin
  perform private.check_student_intake(p_token);
  select * into c from private.student_phone_challenges where id=p_id and proof_hash=p_proof_hash for update;
  if not found or c.verified_at is null or c.expires_at<=now() or c.phone_hash is distinct from p_phone_hash then
    return jsonb_build_object('result','verify_required');
  end if;
  if p_operation is null or coalesce(p_identity_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_invite_hash,'') !~ '^[0-9a-f]{64}$' or coalesce(p_student_hash,'') !~ '^[0-9a-f]{64}$' then
    raise exception 'Invalid credentials' using errcode='23514';
  end if;
  if c.operation_id is not null and c.operation_id is distinct from p_operation then return jsonb_build_object('result','verify_required'); end if;
  perform pg_advisory_xact_lock(hashtextextended(p_phone_hash,3));
  select * into g from private.student_guests where phone_hash=p_phone_hash for update;
  if found then
    if g.identity_hash is distinct from p_identity_hash or g.expires_at<=now() or g.status in ('withdraw_requested','deletion_requested')
      or not exists(select 1 from public.applications where id=g.application_id and not hidden) then return jsonb_build_object('result','review_required'); end if;
    if c.operation_id is not null then
      if g.id<>c.guest_id or g.invite_hash is distinct from p_invite_hash or g.invite_expires_at<=now() then
        return jsonb_build_object('result','verify_required');
      end if;
    else
      if g.status='trial_complete' and (g.resume_until is null or g.resume_until<=now()) then return jsonb_build_object('result','resume_closed'); end if;
      update private.student_guests set invite_hash=p_invite_hash,student_code_hash=p_student_hash,join_attempts=0,
        invite_created_at=now(),invite_expires_at=least(now()+interval '30 minutes',g.expires_at,
          case when g.status='trial_complete' then g.resume_until end),invite_sent_at=null,
        verified_at=c.verified_at,verification_mode=c.mode,revision=revision+1
      where id=g.id returning * into g;
    end if;
  else
    if c.operation_id is not null or r is null then return jsonb_build_object('result','review_required'); end if;
    select guest_retention_days into retention from private.student_intake_settings where trial_resume_days is not null;
    if retention is null then return jsonb_build_object('result','not_configured'); end if;
    if not private.valid_student_availability(r->'availability') or r->>'contact' !~ '^010[0-9]{8}$'
      or r->>'consent' is distinct from 'true' or r->>'paymentTermsAgreed' is distinct from 'true'
      or r->>'tuitionConfirmed' is distinct from 'true' or (r->>'birthYear'='2012' and r->>'ageConfirmed' is distinct from 'true') then
      raise exception 'Invalid student application' using errcode='23514';
    end if;
    select array(select id from public.applications where not hidden and kind in ('trial','consult') and status in ('new','contacted')
      and regexp_replace(contact,'[[:space:]-]','','g')=r->>'contact' and birth_year=(r->>'birthYear')::integer
      and lower(regexp_replace(trim(name),'[[:space:]]+',' ','g'))=lower(regexp_replace(trim(r->>'name'),'[[:space:]]+',' ','g'))
      limit 2) into prior_ids;
    if cardinality(prior_ids)>1 then return jsonb_build_object('result','review_required'); end if;
    if cardinality(prior_ids)=1 then
      a_id:=prior_ids[1];
      update public.applications set availability=r->'availability' where id=a_id and not hidden and status in ('new','contacted');
      if not found then return jsonb_build_object('result','review_required'); end if;
    else
      insert into public.applications(kind,name,contact,guardian_contact,grade,course,level,message,source,plan,birth_year,gender,recent_exam,recent_grade,
      tuition_confirmed,payment_terms_agreed,payment_terms_version,consent_version,consent_at,form_version,marketing_sms,marketing_email,
      marketing_phone,marketing_email_address,marketing_consent_version,availability)
    values('trial',r->>'name',r->>'contact',r->>'guardianContact',r->>'grade',r->>'course',r->>'level',r->>'message',r->>'source',r->>'plan',
      (r->>'birthYear')::integer,r->>'gender',r->>'recentExam',r->>'recentGrade',true,true,'2026-10-25-payment-v1','2026-10-24-v3',now(),3,
      coalesce((r->>'marketingSms')::boolean,false),coalesce((r->>'marketingEmail')::boolean,false),r->>'marketingPhone',r->>'marketingEmailAddress',
      case when r->>'marketingSms'='true' or r->>'marketingEmail'='true' then '2026-10-24-v3' end,r->'availability') returning id into a_id;
    end if;
    insert into private.student_guests(application_id,phone_hash,identity_hash,verified_at,verification_mode,invite_hash,student_code_hash,invite_created_at,invite_expires_at,expires_at)
      values(a_id,p_phone_hash,p_identity_hash,c.verified_at,c.mode,p_invite_hash,p_student_hash,now(),now()+interval '30 minutes',now()+make_interval(days=>retention))
      returning * into g;
  end if;
  update private.student_phone_challenges set operation_id=p_operation,guest_id=g.id where id=c.id;
  return jsonb_build_object('result','accepted','applicationId',g.application_id,'guestId',g.id,'inviteExpiresAt',g.invite_expires_at);
end $$;

create function public.guest_join(p_token text,p_invite_hash text,p_student_hash text,p_session_hash text)
returns text language plpgsql security definer set search_path='' as $$
declare g private.student_guests;
begin
  perform private.check_student_intake(p_token);
  select * into g from private.student_guests where invite_hash=p_invite_hash for update;
  if not found or g.invite_expires_at<=now() or g.expires_at<=now() or g.join_attempts>=5
    or (g.status<>'matching' and not (g.status='trial_complete' and coalesce(g.resume_until>now(),false)))
    or not exists(select 1 from public.applications where id=g.application_id and not hidden) then return 'expired'; end if;
  if g.student_code_hash is distinct from p_student_hash then
    update private.student_guests set join_attempts=join_attempts+1 where id=g.id;
    return 'invalid';
  end if;
  if g.status='trial_complete' then update public.applications set status='contacted' where id=g.application_id and status='closed'; end if;
  update private.student_guests set joined_at=coalesce(joined_at,now()),invite_hash=null,student_code_hash=null,revision=revision+1,
    status='matching',resumed_at=case when g.status='trial_complete' then now() else g.resumed_at end where id=g.id;
  insert into private.student_guest_sessions(token_hash,guest_id,expires_at) values(p_session_hash,g.id,least(now()+interval '7 days',g.expires_at))
    on conflict(guest_id) do update set token_hash=excluded.token_hash,expires_at=excluded.expires_at;
  return 'joined';
end $$;

create function public.guest_get(p_token text,p_session_hash text)
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_student_intake(p_token);
  return (select jsonb_build_object('name',a.name,'course',a.course,'grade',a.grade,'createdAt',a.created_at,'applicationId',a.id,
    'guestId',g.id,'status',g.status,'availability',a.availability,'revision',g.revision,'resumeUntil',g.resume_until,
    'canResume',g.status='trial_complete' and coalesce(g.resume_until>now(),false),'matchingChangesUsed',g.matching_changes_used)
    from private.student_guest_sessions s join private.student_guests g on g.id=s.guest_id join public.applications a on a.id=g.application_id
    where s.token_hash=p_session_hash and s.expires_at>now() and g.expires_at>now() and not a.hidden);
end $$;

create function public.guest_update(p_token text,p_session_hash text,p_revision integer,p_action text,p_slots jsonb default null)
returns text language plpgsql security definer set search_path='' as $$
declare g private.student_guests;
begin
  perform private.check_student_intake(p_token);
  select current_guest.* into g from private.student_guest_sessions s join private.student_guests current_guest on current_guest.id=s.guest_id
    join public.applications a on a.id=current_guest.application_id
    where s.token_hash=p_session_hash and s.expires_at>now() and current_guest.expires_at>now() and not a.hidden for update of current_guest;
  if not found then return 'session_expired'; end if;
  if not exists(select 1 from private.student_guest_sessions where guest_id=g.id and token_hash=p_session_hash and expires_at>now()) then return 'session_expired'; end if;
  if g.revision is distinct from p_revision then return 'changed'; end if;
  if p_action='availability' and g.status='matching' then
    if not private.valid_student_availability(p_slots) then return 'invalid'; end if;
    update public.applications set availability=p_slots where id=g.application_id;
    update private.student_guests set revision=revision+1 where id=g.id;
  elsif p_action='resume' and g.status='trial_complete' and g.resume_until>now() then
    update public.applications set status='contacted' where id=g.application_id and status='closed';
    update private.student_guests set status='matching',resumed_at=now(),revision=revision+1 where id=g.id;
  elsif p_action in ('withdraw','delete') and (g.status in ('matching','trial_complete') or (g.status='withdraw_requested' and p_action='delete')) then
    update private.student_guests set status=case when p_action='delete' then 'deletion_requested' else 'withdraw_requested' end,
      request_at=now(),invite_hash=null,student_code_hash=null,revision=revision+1 where id=g.id;
  else return 'unavailable'; end if;
  return 'saved';
end $$;

create function public.lms_guest_summaries(p_token text,p_ids uuid[])
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_lms_connection(p_token);
  if p_ids is null or cardinality(p_ids)>30 then raise exception 'Invalid consultation selection' using errcode='23514'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('applicationId',a.id,'guestId',g.id,'availability',a.availability,'verificationMode',g.verification_mode,
    'verifiedAt',g.verified_at,'inviteCreatedAt',g.invite_created_at,'inviteSentAt',g.invite_sent_at,'inviteExpiresAt',g.invite_expires_at,
    'inviteOpen',g.invite_hash is not null and g.invite_expires_at>now() and g.expires_at>now() and g.join_attempts<5
      and (g.status='matching' or (g.status='trial_complete' and coalesce(g.resume_until>now(),false))), 'joinedAt',g.joined_at,
    'status',g.status,'requestAt',g.request_at,'resumeUntil',g.resume_until,'matchingChangesUsed',g.matching_changes_used,'revision',g.revision,
    'guardianReviewed',g.guardian_reviewed_at is not null,'siblings',(
      select coalesce(jsonb_agg(jsonb_build_object('applicationId',b.id,'name',b.name,'birthYear',b.birth_year)),'[]'::jsonb) from (
        select sibling.id,sibling.name,sibling.birth_year from public.applications sibling where sibling.id<>a.id and not sibling.hidden
          and regexp_replace(a.guardian_contact,'[^0-9]','','g') ~ '^01[016789][0-9]{7,8}$'
          and regexp_replace(a.guardian_contact,'[^0-9]','','g')=regexp_replace(sibling.guardian_contact,'[^0-9]','','g')
        order by sibling.created_at desc limit 10
      ) b ))),'[]'::jsonb) from private.student_guests g join public.applications a on a.id=g.application_id where a.id=any(p_ids) and not a.hidden);
end $$;

create function public.lms_manage_guest(p_token text,p_id uuid,p_revision integer,p_action text)
returns text language plpgsql security definer set search_path='' as $$
declare g private.student_guests; resume_days integer;
begin
  perform private.check_lms_connection(p_token);
  select g0.* into g from private.student_guests g0 join public.applications a on a.id=g0.application_id
    where a.id=p_id and not a.hidden for update of g0;
  if not found or g.revision is distinct from p_revision then return 'changed'; end if;
  if p_action='guardian_distinct' then
    update private.student_guests set guardian_reviewed_at=now(),revision=revision+1 where id=g.id;
  elsif p_action='trial_complete' and g.status='matching' and g.joined_at is not null and g.expires_at>now() then
    select trial_resume_days into resume_days from private.student_intake_settings;
    if resume_days is null then return 'not_configured'; end if;
    update private.student_guests set status='trial_complete',trial_completed_at=now(),
      resume_until=least(now()+make_interval(days=>resume_days),g.expires_at),revision=revision+1 where id=g.id;
  else return 'unavailable'; end if;
  return 'saved';
end $$;

revoke execute on function private.check_student_intake(text) from public,anon,authenticated;
revoke execute on function private.student_verified_intake_required(),private.valid_student_availability(jsonb) from public;
grant execute on function private.student_verified_intake_required(),private.valid_student_availability(jsonb) to anon,authenticated;
revoke execute on function public.guest_phone_start(text,uuid,text,text,text,text),public.guest_phone_verify(text,uuid,text,text),
  public.guest_intake_submit(text,uuid,text,text,text,uuid,jsonb,text,text),public.guest_join(text,text,text,text),public.guest_get(text,text),
  public.guest_update(text,text,integer,text,jsonb),public.lms_guest_summaries(text,uuid[]),public.lms_manage_guest(text,uuid,integer,text) from public;
grant execute on function public.guest_phone_start(text,uuid,text,text,text,text),public.guest_phone_verify(text,uuid,text,text),
  public.guest_intake_submit(text,uuid,text,text,text,uuid,jsonb,text,text),public.guest_join(text,text,text,text),public.guest_get(text,text),
  public.guest_update(text,text,integer,text,jsonb),public.lms_guest_summaries(text,uuid[]),public.lms_manage_guest(text,uuid,integer,text) to anon,authenticated;

commit;
