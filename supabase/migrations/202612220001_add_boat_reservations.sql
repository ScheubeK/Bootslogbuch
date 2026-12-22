-- Gemeinsamer Belegungskalender pro Boot.
-- Zeitbereiche werden halb-offen gespeichert: Eine Reservierung, die um 12:00
-- endet, kollidiert nicht mit einer anderen, die genau um 12:00 beginnt.

create extension if not exists btree_gist;

create table public.boat_reservations (
  id uuid primary key default gen_random_uuid(),
  boat_id uuid not null references public.boats(id) on delete cascade,
  reserved_by uuid not null references public.profiles(id) on delete restrict,
  start_at timestamptz not null,
  end_at timestamptz not null,
  all_day boolean not null default true,
  note text not null default '' check (char_length(note) <= 250),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_at > start_at),
  exclude using gist (
    boat_id with =,
    tstzrange(start_at, end_at, '[)') with &&
  )
);

create index boat_reservations_boat_start_at_idx
  on public.boat_reservations (boat_id, start_at);

create trigger boat_reservations_set_updated_at before update on public.boat_reservations
for each row execute function public.set_updated_at();

alter table public.boat_reservations enable row level security;

create policy "Crew can read boat reservations"
on public.boat_reservations for select to authenticated
using (public.is_boat_member(boat_id));

create policy "Crew can create own reservations"
on public.boat_reservations for insert to authenticated
with check (public.is_boat_member(boat_id) and reserved_by = auth.uid());

create policy "Crew can update own reservations and owners manage all"
on public.boat_reservations for update to authenticated
using (reserved_by = auth.uid() or public.is_boat_owner(boat_id))
with check (
  public.is_boat_member(boat_id)
  and (reserved_by = auth.uid() or public.is_boat_owner(boat_id))
);

create policy "Crew can delete own reservations and owners manage all"
on public.boat_reservations for delete to authenticated
using (reserved_by = auth.uid() or public.is_boat_owner(boat_id));

grant select, insert, update, delete on public.boat_reservations to authenticated;
