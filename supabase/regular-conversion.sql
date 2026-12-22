begin;

create table private.regular_conversions (
  match_id uuid primary key references private.trial_matches(id) on delete cascade,
  requested_at timestamptz not null default now(),
  student_id uuid,
  approved_by uuid,
  approved_at timestamptz,
  linked_at timestamptz,
  check ((student_id is null) = (approved_at is null)),
  check ((approved_by is null) = (approved_at is null)),
  check (linked_at is null or approved_at is not null)
);
alter table private.regular_conversions enable row level security;
revoke all on private.regular_conversions from public,anon,authenticated;
create index regular_conversion_student on private.regular_conversions(student_id) where linked_at is not null;

create function public.guest_regular_conversion(p_token text,p_session_hash text,p_match uuid,p_action text,p_student uuid default null)
returns text language plpgsql security definer set search_path='' as $$
declare conversion private.regular_conversions; guest uuid;
begin
  perform private.check_student_intake(p_token);
  select g.id into guest from private.student_guest_sessions s join private.student_guests g on g.id=s.guest_id
    join private.trial_matches m on m.guest_id=g.id
    where s.token_hash=p_session_hash and s.expires_at>now() and g.expires_at>now() and m.id=p_match
    for update of g;
  if not found then return 'unavailable'; end if;
  select * into conversion from private.regular_conversions where match_id=p_match for update;
  if conversion.linked_at is not null then
    return case when p_student=conversion.student_id or (p_student is null and p_action='status') then 'linked' else 'unavailable' end;
  end if;
  if exists(select 1 from private.regular_conversions c join private.trial_matches m on m.id=c.match_id
    where m.guest_id=guest and c.linked_at is not null) then return 'unavailable'; end if;
  if not exists(select 1 from private.open_trial_matches m join private.trial_lessons l on l.match_id=m.id
    where m.id=p_match and l.lesson_completed_at is not null and l.cancelled_at is null) then
    return 'unavailable';
  end if;
  if p_action='request' then
    insert into private.regular_conversions(match_id) values(p_match) on conflict do nothing;
    return case when conversion.approved_at is null then 'requested' else 'approved' end;
  end if;
  if p_action='status' then
    return case when conversion.approved_at is not null then 'approved' when conversion.match_id is not null then 'requested' else 'eligible' end;
  end if;
  if p_action='confirm' and conversion.approved_at is not null then
    if p_student is distinct from conversion.student_id then return 'wrong_account'; end if;
    update private.regular_conversions set linked_at=now() where match_id=p_match;
    -- Keep existing trial completion and settlement paths available to the assigned tutor.
    return 'linked';
  end if;
  return 'unavailable';
end $$;

create function public.lms_regular_conversion(p_token text,p_application uuid,p_actor uuid,p_student uuid default null,p_expected_match uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare active_match private.trial_matches; conversion private.regular_conversions; guest uuid;
begin
  perform private.check_lms_connection(p_token);
  if p_actor is null then raise exception 'Forbidden' using errcode='42501'; end if;
  select id into guest from private.student_guests where application_id=p_application for update;
  select m.* into active_match from private.trial_matches m join private.regular_conversions c on c.match_id=m.id
    where m.guest_id=guest and (m.closed_at is null or c.linked_at is not null)
    order by (c.linked_at is null) desc,m.assigned_at desc,m.id limit 1;
  if not found then return null; end if;
  select * into conversion from private.regular_conversions where match_id=active_match.id for update;
  if p_student is not null then
    if p_expected_match is distinct from active_match.id then return jsonb_build_object('state','changed'); end if;
    if conversion.student_id is not null and conversion.student_id<>p_student then return jsonb_build_object('state','changed'); end if;
    if conversion.approved_at is null then
      if not exists(select 1 from private.open_trial_matches where id=active_match.id) then return jsonb_build_object('state','changed'); end if;
      update private.regular_conversions set student_id=p_student,approved_by=p_actor,approved_at=now() where match_id=active_match.id;
      conversion.approved_at:=now();
    end if;
  end if;
  return jsonb_build_object('state',case when conversion.linked_at is not null then 'linked'
    when conversion.approved_at is not null then 'approved' else 'requested' end,
    'matchId',active_match.id,'tutorId',active_match.tutor_id,'studentId',coalesce(conversion.student_id,p_student));
end $$;

-- The portal checks the current LMS session and (for tutors) active LMS assignment before calling.
create function public.regular_conversion_chat(p_token text,p_actor uuid,p_role text,p_match uuid,p_before bigint,
  p_client uuid default null,p_body text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare matched private.trial_matches; conversion private.regular_conversions; student_name text;
begin
  perform private.check_trial_tutor(p_token);
  if p_actor is null or p_role is null or p_role not in ('student','tutor') then return null; end if;
  if p_match is null then
    return (select coalesce(jsonb_agg(jsonb_build_object('id',m.id,'name',case when p_role='student' then m.tutor_name else a.name end,'studentId',c.student_id) order by c.linked_at desc),'[]'::jsonb)
      from private.regular_conversions c join private.trial_matches m on m.id=c.match_id
      join private.student_guests g on g.id=m.guest_id join public.applications a on a.id=g.application_id
      where ((p_role='student' and c.student_id=p_actor) or (p_role='tutor' and m.tutor_id=p_actor)) and c.linked_at is not null and not a.hidden and g.status<>'deletion_requested');
  end if;
  select mc.* into conversion from private.regular_conversions mc where mc.match_id=p_match and mc.linked_at is not null;
  if not found then return null; end if;
  select tm.* into matched from private.trial_matches tm where tm.id=p_match;
  if not found or not ((p_role='student' and p_actor=conversion.student_id) or (p_role='tutor' and p_actor=matched.tutor_id)) then return null; end if;
  select a.name into student_name from private.student_guests g join public.applications a on a.id=g.application_id
    where g.id=matched.guest_id and not a.hidden and g.status<>'deletion_requested';
  if not found then return null; end if;
  if p_client is not null then
    return jsonb_build_object('result',private.store_trial_message(matched.id,p_client,case when p_role='student' then 'guest' else 'tutor' end,p_body));
  end if;
  return jsonb_build_object('id',matched.id,'studentId',conversion.student_id,'tutorName',matched.tutor_name,'studentName',student_name,
    'trial',(select jsonb_build_object('start',l.starts_at,'minutes',l.minutes,'completedAt',l.lesson_completed_at)
      from private.trial_lessons l where l.match_id=matched.id)) || private.trial_chat(matched.id,p_before);
end $$;

revoke execute on function public.guest_regular_conversion(text,text,uuid,text,uuid),public.lms_regular_conversion(text,uuid,uuid,uuid,uuid),
  public.regular_conversion_chat(text,uuid,text,uuid,bigint,uuid,text) from public,authenticated;
grant execute on function public.guest_regular_conversion(text,text,uuid,text,uuid),public.lms_regular_conversion(text,uuid,uuid,uuid,uuid),
  public.regular_conversion_chat(text,uuid,text,uuid,bigint,uuid,text) to anon;
notify pgrst, 'reload schema';
commit;
