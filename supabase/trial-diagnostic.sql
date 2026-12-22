begin;

-- Returns an application identifier only to the server that verified the LMS session.
-- A former trial tutor cannot retain access through a historic match.
create function public.portal_diagnostic_applications(
  p_token text, p_actor uuid, p_scope text, p_reference uuid
) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  perform private.check_trial_tutor(p_token);
  if p_actor is null or p_reference is null then return '[]'::jsonb; end if;

  if p_scope = 'trial_tutor' then
    return (select coalesce(jsonb_agg(g.application_id), '[]'::jsonb)
      from private.open_trial_matches m
      join private.student_guests g on g.id=m.guest_id
      where m.id=p_reference and m.tutor_id=p_actor
        and not exists (
          select 1 from private.regular_conversions c
          join private.trial_matches history on history.id=c.match_id
          where history.guest_id=g.id and c.linked_at is not null
        ));
  end if;

  -- The regular tutor branch also requires a fresh, successful LMS workspace
  -- lookup for p_reference using the actor's own access token.
  if (p_scope = 'regular_student' and p_actor=p_reference) or p_scope = 'regular_tutor' then
    return (select coalesce(jsonb_agg(links.application_id order by links.linked_at desc), '[]'::jsonb)
      from (
        select g.application_id, max(c.linked_at) as linked_at
        from private.regular_conversions c
        join private.trial_matches m on m.id=c.match_id
        join private.student_guests g on g.id=m.guest_id
        join public.applications a on a.id=g.application_id
        where c.student_id=p_reference and c.linked_at is not null
          and not a.hidden and g.status not in ('withdraw_requested','deletion_requested')
        group by g.application_id
        order by max(c.linked_at) desc
      ) links);
  end if;
  return '[]'::jsonb;
end $$;

revoke all on function public.portal_diagnostic_applications(text,uuid,text,uuid) from public, anon, authenticated;
grant execute on function public.portal_diagnostic_applications(text,uuid,text,uuid) to anon;
commit;
