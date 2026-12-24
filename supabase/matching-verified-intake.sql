-- 학생 게스트 인증 SQL이 이미 설치된 홍보 DB에서 matching-intake.sql 다음에 적용합니다.
begin;

create or replace function public.guest_intake_submit(p_token text,p_id uuid,p_proof_hash text,p_phone_hash text,p_identity_hash text,
  p_operation uuid,p_application jsonb,p_invite_hash text,p_student_hash text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare c private.student_phone_challenges; g private.student_guests; a_id uuid; retention integer; prior_ids uuid[]; r jsonb:=p_application;
begin
  perform private.check_student_intake(p_token);
  if r ? 'matchingProfile' and (not private.valid_student_matching_profile(r->'matchingProfile')
     or r->'matchingProfile'->'availability' is distinct from r->'availability') then
    raise exception 'Invalid matching profile' using errcode='23514';
  end if;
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
      if r ? 'matchingProfile' and g.status='matching' then
        update public.applications set availability=r->'availability',matching_profile=r->'matchingProfile'
        where id=g.application_id and not hidden and status in ('new','contacted');
      end if;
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
      update public.applications set availability=r->'availability', matching_profile=coalesce(r->'matchingProfile',matching_profile) where id=a_id and not hidden and status in ('new','contacted');
      if not found then return jsonb_build_object('result','review_required'); end if;
    else
      insert into public.applications(kind,name,contact,guardian_contact,grade,course,level,message,source,plan,birth_year,gender,recent_exam,recent_grade,
      tuition_confirmed,payment_terms_agreed,payment_terms_version,consent_version,consent_at,form_version,marketing_sms,marketing_email,
      marketing_phone,marketing_email_address,marketing_consent_version,availability,matching_profile)
    values('trial',r->>'name',r->>'contact',r->>'guardianContact',r->>'grade',r->>'course',r->>'level',r->>'message',r->>'source',r->>'plan',
      (r->>'birthYear')::integer,r->>'gender',r->>'recentExam',r->>'recentGrade',true,true,'2026-10-25-payment-v1','2026-10-24-v3',now(),3,
      coalesce((r->>'marketingSms')::boolean,false),coalesce((r->>'marketingEmail')::boolean,false),r->>'marketingPhone',r->>'marketingEmailAddress',
      case when r->>'marketingSms'='true' or r->>'marketingEmail'='true' then '2026-10-24-v3' end,r->'availability',r->'matchingProfile') returning id into a_id;
    end if;
    insert into private.student_guests(application_id,phone_hash,identity_hash,verified_at,verification_mode,invite_hash,student_code_hash,invite_created_at,invite_expires_at,expires_at)
      values(a_id,p_phone_hash,p_identity_hash,c.verified_at,c.mode,p_invite_hash,p_student_hash,now(),now()+interval '30 minutes',now()+make_interval(days=>retention))
      returning * into g;
  end if;
  update private.student_phone_challenges set operation_id=p_operation,guest_id=g.id where id=c.id;
  return jsonb_build_object('result','accepted','applicationId',g.application_id,'guestId',g.id,'inviteExpiresAt',g.invite_expires_at);
end $$;

commit;
