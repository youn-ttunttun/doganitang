begin;

create table private.notification_options (
  singleton boolean primary key default true check(singleton),
  simulation boolean not null default false,
  immediate_simulation boolean not null default false,
  delay_minutes integer check(delay_minutes between 1 and 10080)
);
insert into private.notification_options(singleton) values(true);

create table private.notification_events (
  id uuid primary key default gen_random_uuid(),
  event_key text not null unique,
  kind text not null check(kind in ('phone','invite','accepted','contract','assigned','chat','delay','availability','enrolled')),
  audience text not null check(audience in ('guest','student','tutor','applicant')),
  subject uuid not null,
  recipient uuid,
  destination text check(destination is null or (destination like '/%' and left(destination,2)<>'//')),
  due_at timestamptz not null default now(),
  expires_at timestamptz,
  channel text not null check(channel in ('sms','alimtalk')),
  attempts integer not null default 0,
  status text not null default 'pending' check(status in ('pending','simulated','simulated_failed','expired','cancelled','accepted','delivered','failed')),
  created_at timestamptz not null default now()
);
create index notification_recent on private.notification_events(created_at desc,id);
create table private.notification_attempts (
  event_id uuid not null references private.notification_events(id) on delete cascade,
  attempt integer not null,
  channel text not null check(channel in ('sms','alimtalk','app')),
  status text not null,
  reason text,
  attempted_at timestamptz not null default now(),
  primary key(event_id,attempt)
);
alter table private.notification_options enable row level security;
alter table private.notification_events enable row level security;
alter table private.notification_attempts enable row level security;
revoke all on private.notification_options,private.notification_events,private.notification_attempts from public,anon,authenticated;

create function private.queue_notice(p_key text,p_kind text,p_audience text,p_subject uuid,p_recipient uuid,
    p_due timestamptz default now(),p_expires timestamptz default null,p_destination text default null) returns uuid
language sql set search_path='' as $$
  insert into private.notification_events(event_key,kind,audience,subject,recipient,due_at,expires_at,channel,destination)
    values(p_key,p_kind,p_audience,p_subject,p_recipient,p_due,p_expires,
      case when p_kind in ('phone','invite') then 'sms' else 'alimtalk' end,p_destination)
    on conflict(event_key) do nothing returning id
$$;

create function private.notice_log() returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('simulation',(select simulation from private.notification_options where singleton),
    'events',coalesce(jsonb_agg(to_jsonb(e) - 'event_key' - 'recipient' ||
      jsonb_build_object('history',coalesce((select jsonb_agg(to_jsonb(a)-'event_id' order by a.attempt)
        from private.notification_attempts a where a.event_id=e.id),'[]'::jsonb))), '[]'::jsonb))
  from (select * from private.notification_events order by created_at desc,id limit 60) e
$$;

-- The application-specific eligibility function is resolved when a run is attempted.
create function private.simulate_notice(p_event uuid,p_expected integer,p_fail boolean) returns text
language plpgsql set search_path='' as $$
declare row private.notification_events; result text; failure text;
begin
  if not exists(select 1 from private.notification_options where singleton and simulation) then return 'disabled'; end if;
  select * into row from private.notification_events where id=p_event for update;
  if not found or p_expected is distinct from row.attempts or row.status not in ('pending','simulated_failed')
    or row.attempts>=5 or row.due_at>now() then return 'unavailable'; end if;
  if row.expires_at<=now() then
    result:='expired'; failure:='유효 시간이 지났습니다.';
  elsif private.notice_recipient_current(row) is not true then
    result:='cancelled'; failure:='현재 수신 조건에 해당하지 않습니다.';
  elsif p_fail is true then
    result:='simulated_failed'; failure:='개발용 수신 오류를 재현했습니다.';
  else
    result:='simulated';
  end if;
  update private.notification_events set status=result,attempts=row.attempts+1 where id=row.id;
  insert into private.notification_attempts(event_id,attempt,channel,status,reason) values(row.id,row.attempts+1,row.channel,result,failure);
  return result;
end $$;

revoke execute on function private.queue_notice(text,text,text,uuid,uuid,timestamptz,timestamptz,text),
  private.notice_log(),private.simulate_notice(uuid,integer,boolean) from public,anon,authenticated;

create function private.notice_recipient_current(e private.notification_events) returns boolean
language plpgsql stable set search_path='' as $$
begin
  if e.kind='phone' then
    return exists(select 1 from private.student_phone_challenges c where c.id=e.subject and c.expires_at>now());
  end if;
  if e.kind='invite' then
    return exists(select 1 from private.student_guests g join public.applications a on a.id=g.application_id
      where g.id=e.subject and g.invite_expires_at=e.expires_at and g.invite_hash is not null
       and not a.hidden and ((g.status='matching' and a.status in ('new','contacted'))
         or (g.status='trial_complete' and g.resume_until>now() and a.status in ('new','contacted','closed'))));
  end if;
  if e.kind in ('delay','availability') then
    return exists(select 1 from private.student_guests g join public.applications a on a.id=g.application_id
      where g.id=e.subject and g.status='matching' and g.expires_at>now() and not a.hidden and a.status in ('new','contacted')
        and ((e.kind='availability' and e.event_key='availability:'||g.id||':'||g.revision)
          or (e.kind='delay' and not exists(select 1 from private.open_trial_matches m where m.guest_id=g.id))));
  end if;
  if e.kind='enrolled' or e.destination like '/app/student/chat/%' or e.destination like '/app/tutor/chat/%' then
    return exists(select 1 from private.regular_conversions c join private.trial_matches m on m.id=c.match_id
      join private.student_guests g on g.id=m.guest_id join public.applications a on a.id=g.application_id
      where c.match_id=e.subject and c.linked_at is not null and not a.hidden and g.status<>'deletion_requested'
        and ((e.audience='student' and e.recipient=c.student_id) or (e.audience='tutor' and e.recipient=m.tutor_id)));
  end if;
  return exists(select 1 from private.open_trial_matches m where m.id=e.subject
    and ((e.audience='guest' and e.recipient=m.guest_id) or (e.audience='tutor' and e.recipient=m.tutor_id)));
end $$;

create function private.record_guest_notice() returns trigger
language plpgsql security definer set search_path='' as $$
declare queued uuid; development boolean;
begin
  if tg_table_name='student_phone_challenges' then
    queued:=private.queue_notice('phone:'||new.id,'phone','guest',new.id,null,now(),new.expires_at);
    development:=new.mode='development';
  else
    if new.invite_hash is null or new.invite_expires_at<=now() then return new; end if;
    if tg_op='UPDATE' and new.invite_hash is not distinct from old.invite_hash then return new; end if;
    queued:=private.queue_notice('invite:'||new.id||':'||extract(epoch from new.invite_created_at),'invite','guest',new.id,new.id,now(),new.invite_expires_at);
    development:=new.verification_mode='development';
  end if;
  if queued is not null and development and exists(select 1 from private.notification_options where simulation and immediate_simulation) then
    perform private.simulate_notice(queued,0,false);
  end if;
  return new;
end $$;
create trigger queue_phone_notice after insert on private.student_phone_challenges for each row execute function private.record_guest_notice();
create trigger queue_invite_notice after insert or update of invite_hash on private.student_guests for each row execute function private.record_guest_notice();

create function private.record_match_notice() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  perform private.queue_notice('assigned:'||new.id||':guest','assigned','guest',new.id,new.guest_id,now(),null,'/guest/chat/'||new.id);
  perform private.queue_notice('assigned:'||new.id||':tutor','assigned','tutor',new.id,new.tutor_id,now(),null,'/app/tutor/trials/'||new.id);
  return new;
end $$;
create trigger queue_assignment_notice after insert on private.trial_matches for each row execute function private.record_match_notice();

create function private.record_chat_notice() returns trigger
language plpgsql security definer set search_path='' as $$
declare m private.trial_matches; regular uuid; audience text; target uuid; path text; moment timestamptz;
begin
  select * into m from private.trial_matches where id=new.match_id;
  select student_id into regular from private.regular_conversions where match_id=m.id and linked_at is not null;
  if new.sender='guest' then
    audience:='tutor'; target:=m.tutor_id;
    path:=case when regular is not null then '/app/tutor/chat/' else '/app/tutor/trials/' end;
  elsif regular is not null then
    audience:='student'; target:=regular; path:='/app/student/chat/';
  else
    audience:='guest'; target:=m.guest_id; path:='/guest/chat/';
  end if;
  moment:=date_bin(interval '5 minutes',new.sent_at,timestamptz '2000-01-01T00:00:00Z');
  perform private.queue_notice('chat:'||m.id||':'||audience||':'||extract(epoch from moment),'chat',audience,m.id,target,
    moment+interval '5 minutes',moment+interval '1 day',path||m.id);
  return new;
end $$;
create trigger queue_chat_notice after insert on private.trial_messages for each row execute function private.record_chat_notice();

create function private.record_enrollment_notice() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  perform private.queue_notice('enrolled:'||new.match_id,'enrolled','student',new.match_id,new.student_id,now(),null,'/app/student/schedule');
  return new;
end $$;
create trigger queue_enrollment_notice after update of linked_at on private.regular_conversions for each row
  when (old.linked_at is null and new.linked_at is not null) execute function private.record_enrollment_notice();

create function public.lms_notification_log(p_token text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_lms_connection(p_token);
  return private.notice_log();
end $$;

create function public.lms_simulate_notice(p_token text,p_event uuid,p_expected integer,p_fail boolean) returns text
language plpgsql security definer set search_path='' as $$
begin
  perform private.check_lms_connection(p_token);
  return private.simulate_notice(p_event,p_expected,p_fail);
end $$;

create function public.lms_queue_matching_delays(p_token text) returns integer
language plpgsql security definer set search_path='' as $$
declare count_ready integer;
begin
  perform private.check_lms_connection(p_token);
  insert into private.notification_events(event_key,kind,audience,subject,recipient,channel,destination)
    select 'delay:'||g.id||':'||extract(epoch from coalesce(g.resumed_at,g.joined_at)), 'delay','guest',g.id,g.id,'alimtalk','/guest'
    from private.student_guests g join public.applications a on a.id=g.application_id
    cross join private.notification_options o
    where o.delay_minutes is not null and coalesce(g.resumed_at,g.joined_at)+make_interval(mins=>o.delay_minutes)<=now()
      and g.status='matching' and g.expires_at>now() and not a.hidden and a.status in ('new','contacted')
      and not exists(select 1 from private.open_trial_matches m where m.guest_id=g.id)
    on conflict(event_key) do nothing;
  get diagnostics count_ready=row_count;
  return count_ready;
end $$;

create function public.lms_queue_availability_request(p_token text,p_application uuid) returns text
language plpgsql security definer set search_path='' as $$
declare g private.student_guests;
begin
  perform private.check_lms_connection(p_token);
  select current_guest.* into g from private.student_guests current_guest join public.applications a on a.id=current_guest.application_id
    where a.id=p_application and not a.hidden and a.status in ('new','contacted')
      and current_guest.status='matching' and current_guest.joined_at is not null and current_guest.expires_at>now();
  if not found then return 'unavailable'; end if;
  perform private.queue_notice('availability:'||g.id||':'||g.revision,'availability','guest',g.id,g.id,now(),null,'/guest/availability');
  return 'queued';
end $$;

revoke execute on function private.notice_recipient_current(private.notification_events),private.record_guest_notice(),
  private.record_match_notice(),private.record_chat_notice(),private.record_enrollment_notice() from public,anon,authenticated;
revoke execute on function public.lms_notification_log(text),public.lms_simulate_notice(text,uuid,integer,boolean),
  public.lms_queue_matching_delays(text),public.lms_queue_availability_request(text,uuid) from public,authenticated;
grant execute on function public.lms_notification_log(text),public.lms_simulate_notice(text,uuid,integer,boolean),
  public.lms_queue_matching_delays(text),public.lms_queue_availability_request(text,uuid) to anon;

notify pgrst, 'reload schema';
commit;
