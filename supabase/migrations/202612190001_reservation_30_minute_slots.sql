-- Keep existing reservations intact while requiring the new slot rules for
-- reservations that are newly created or whose time/duration is changed.
begin;

alter table public.reservations
  drop constraint if exists reservations_duration_minutes_check;

-- Legacy 15/45-minute reservations remain readable and can still be cancelled.
-- New rows are limited by the trigger below.
alter table public.reservations
  add constraint reservations_duration_minutes_check
  check (duration_minutes in (15, 30, 45, 60, 90, 120));

create or replace function public.guard_reservation_slot_alignment()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  should_validate boolean;
begin
  if tg_op = 'INSERT' then
    should_validate := true;
  else
    should_validate := new.start_time is distinct from old.start_time
      or new.duration_minutes is distinct from old.duration_minutes;
  end if;

  if should_validate then
    if new.duration_minutes not in (30, 60, 90, 120) then
      raise exception 'INVALID_DURATION';
    end if;

    if extract(minute from new.start_time)::integer % 30 <> 0 then
      raise exception 'INVALID_SLOT';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.guard_reservation_slot_alignment() from public;

drop trigger if exists reservations_slot_alignment_guard on public.reservations;
create trigger reservations_slot_alignment_guard
before insert or update on public.reservations
for each row execute function public.guard_reservation_slot_alignment();

-- The 60-minute child course is the only changed price. Existing reservation
-- rows do not store prices and are intentionally not updated.
update public.pricing_items
set price = '2,200円',
    description = E'ブタさんとのふれあい　60分\nフリードリンク・本日のお菓子付き'
where label = '3〜12歳・60分'
  and price = '2,000円'
  and published = true;

commit;
