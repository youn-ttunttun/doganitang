-- Apply after trial-booking.sql. A cancellation corrects a confirmation record.
begin;

create table if not exists private.trial_payment_cancellations (
  id bigint generated always as identity primary key,
  lesson_id uuid not null references private.trial_lessons(id),
  amount_krw integer not null check (amount_krw > 0),
  confirmed_by uuid not null,
  confirmed_at timestamptz not null,
  cancelled_by uuid not null,
  cancelled_at timestamptz not null default now(),
  reason text not null check (char_length(reason) between 1 and 500)
);
create index if not exists trial_payment_cancellations_lesson
  on private.trial_payment_cancellations(lesson_id, id desc);
alter table private.trial_payment_cancellations enable row level security;
revoke all on private.trial_payment_cancellations from public, anon, authenticated;

create or replace function public.lms_cancel_trial_deposit(
  p_token text, p_actor uuid, p_id uuid, p_expected integer, p_reason text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  lesson private.trial_lessons;
  payment private.trial_payments;
  reason text := btrim(coalesce(p_reason, ''));
begin
  perform private.check_lms_connection(p_token);
  if p_actor is null or char_length(reason) not between 1 and 500 then return 'invalid_reason'; end if;

  select * into lesson from private.trial_lessons where id = p_id for update;
  if not found or lesson.revision is distinct from p_expected then return 'changed'; end if;
  if lesson.lesson_completed_at is not null or lesson.consult_completed_at is not null
    or exists (select 1 from private.trial_payouts where lesson_id = p_id) then
    return 'completion_recorded';
  end if;

  delete from private.trial_payments where lesson_id = p_id returning * into payment;
  if not found then return 'unavailable'; end if;

  insert into private.trial_payment_cancellations
    (lesson_id, amount_krw, confirmed_by, confirmed_at, cancelled_by, reason)
  values (payment.lesson_id, payment.amount_krw, payment.confirmed_by, payment.confirmed_at, p_actor, reason);
  update private.trial_lessons set revision = revision + 1 where id = p_id;
  return 'saved';
end
$$;

create or replace function public.lms_trial_deposit_history(
  p_token text, p_id uuid
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform private.check_lms_connection(p_token);
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'id', c.id, 'confirmedAt', c.confirmed_at, 'cancelledAt', c.cancelled_at,
      'amount', c.amount_krw, 'reason', c.reason
    ) order by c.id desc), '[]'::jsonb)
    from private.trial_payment_cancellations c where c.lesson_id = p_id);
end
$$;

revoke all on function public.lms_cancel_trial_deposit(text, uuid, uuid, integer, text),
  public.lms_trial_deposit_history(text, uuid) from public;
grant execute on function public.lms_cancel_trial_deposit(text, uuid, uuid, integer, text),
  public.lms_trial_deposit_history(text, uuid) to anon, authenticated;

commit;
