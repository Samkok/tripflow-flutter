-- When a stop was marked visited, for "Visited 09:34" on the day list.
--
-- New builds send done_at with the moment of the tap (so a tap made offline
-- keeps its own time). The trigger covers everything else: builds that only
-- send is_done get the time of the save when the stop turns visited, and
-- un-marking a stop clears it. A stop that was already visited keeps what
-- it has (an old build re-saving it doesn't stamp it with that moment).

alter table public.locations
  add column if not exists done_at timestamptz;

create or replace function public.locations_done_at_sync()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if coalesce(new.is_done, false) then
    if new.done_at is null
       and (tg_op = 'INSERT' or not coalesce(old.is_done, false)) then
      new.done_at := now();
    end if;
  else
    new.done_at := null;
  end if;
  return new;
end;
$$;

drop trigger if exists locations_done_at_sync on public.locations;
create trigger locations_done_at_sync
  before insert or update of is_done, done_at on public.locations
  for each row execute function public.locations_done_at_sync();

comment on column public.locations.done_at is
  'When the stop was marked visited (is_done). Null while not done.';
