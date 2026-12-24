-- Bootslogbuch Cloud – vollständiges Setup für eine neue Supabase-Datenbank
--
-- Ausschliesslich in einer leeren Supabase-Datenbank im SQL Editor ausführen.
-- Dieses Skript enthält den aktuellen Endstand aller Migrationen in Reihenfolge.
-- Google-/E-Mail-Login wird danach separat in Supabase Auth konfiguriert.
-- Nicht auf einer bereits produktiv genutzten Datenbank ausführen.

-- =============================================================================
-- Beginn: 202611170001_initial_schema.sql
-- =============================================================================
-- Bootslogbuch: gemeinsamer Datenbereich pro Boot.
-- Diese Migration wird im Supabase SQL Editor ausgeführt oder später über die
-- Supabase CLI angewendet. Alle Tabellen sind durch Row Level Security geschützt.

create extension if not exists pgcrypto;

create type public.boat_role as enum ('owner', 'crew');
create type public.cost_category as enum ('Treibstoff', 'Versicherungen', 'Steuern', 'Bootsplatz', 'Unterhalt');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null unique,
  display_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.boats (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(trim(name)) between 1 and 80),
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.boat_memberships (
  boat_id uuid not null references public.boats(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role public.boat_role not null default 'crew',
  created_at timestamptz not null default now(),
  primary key (boat_id, user_id)
);

create table public.boat_invitations (
  id uuid primary key default gen_random_uuid(),
  boat_id uuid not null references public.boats(id) on delete cascade,
  email text not null check (email = lower(email)),
  role public.boat_role not null default 'crew' check (role = 'crew'),
  token uuid not null unique default gen_random_uuid(),
  invited_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '14 days'),
  accepted_at timestamptz,
  unique (boat_id, email)
);

create table public.trips (
  id uuid primary key default gen_random_uuid(),
  boat_id uuid not null references public.boats(id) on delete cascade,
  start_at timestamptz not null,
  end_at timestamptz not null,
  engine_start numeric(10, 2) not null check (engine_start >= 0),
  engine_end numeric(10, 2) not null check (engine_end >= engine_start),
  wine_bottles integer not null default 0 check (wine_bottles between 0 and 99),
  remarks text not null default '',
  weather text,
  temperature_c numeric(5, 1),
  wind_kmh numeric(5, 1),
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (end_at >= start_at)
);

create table public.costs (
  id uuid primary key default gen_random_uuid(),
  boat_id uuid not null references public.boats(id) on delete cascade,
  cost_date date not null,
  category public.cost_category not null,
  description text not null default '',
  amount_chf numeric(12, 2) not null check (amount_chf >= 0),
  litres numeric(10, 2) check (litres is null or litres >= 0),
  price_per_litre numeric(10, 3) check (price_per_litre is null or price_per_litre >= 0),
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (
    (category = 'Treibstoff' and (litres is null or price_per_litre is null or litres * price_per_litre >= 0))
    or (category <> 'Treibstoff' and litres is null and price_per_litre is null)
  )
);

create index trips_boat_start_at_idx on public.trips (boat_id, start_at desc);
create index costs_boat_date_idx on public.costs (boat_id, cost_date desc);
create index invitations_email_idx on public.boat_invitations (email) where accepted_at is null;

create function public.set_updated_at()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger profiles_set_updated_at before update on public.profiles
for each row execute function public.set_updated_at();
create trigger boats_set_updated_at before update on public.boats
for each row execute function public.set_updated_at();
create trigger trips_set_updated_at before update on public.trips
for each row execute function public.set_updated_at();
create trigger costs_set_updated_at before update on public.costs
for each row execute function public.set_updated_at();

create function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  insert into public.profiles (id, email, display_name)
  values (
    new.id,
    lower(new.email),
    nullif(trim(coalesce(new.raw_user_meta_data ->> 'display_name', '')), '')
  )
  on conflict (id) do nothing;
  return new;
end;
$$;

create trigger on_auth_user_created
after insert on auth.users
for each row execute procedure public.handle_new_user();

-- Security-definer helpers avoid RLS recursion in the policies below.
create function public.is_boat_member(target_boat_id uuid)
returns boolean
language sql
stable
security definer set search_path = public
as $$
  select exists (
    select 1 from public.boat_memberships
    where boat_id = target_boat_id and user_id = auth.uid()
  );
$$;

create function public.is_boat_owner(target_boat_id uuid)
returns boolean
language sql
stable
security definer set search_path = public
as $$
  select exists (
    select 1 from public.boat_memberships
    where boat_id = target_boat_id and user_id = auth.uid() and role = 'owner'
  );
$$;

create function public.can_view_profile(target_profile_id uuid)
returns boolean
language sql
stable
security definer set search_path = public
as $$
  select target_profile_id = auth.uid() or exists (
    select 1
    from public.boat_memberships mine
    join public.boat_memberships theirs on theirs.boat_id = mine.boat_id
    where mine.user_id = auth.uid() and theirs.user_id = target_profile_id
  );
$$;

create function public.create_boat(boat_name text)
returns uuid
language plpgsql
security definer set search_path = public
as $$
declare
  new_boat_id uuid;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  insert into public.boats (name, created_by)
  values (trim(boat_name), auth.uid())
  returning id into new_boat_id;

  insert into public.boat_memberships (boat_id, user_id, role)
  values (new_boat_id, auth.uid(), 'owner');

  return new_boat_id;
end;
$$;

create function public.accept_boat_invitation(invitation_token uuid)
returns uuid
language plpgsql
security definer set search_path = public
as $$
declare
  invitation public.boat_invitations;
  current_email text;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  current_email := lower(coalesce(auth.jwt() ->> 'email', ''));
  select * into invitation
  from public.boat_invitations
  where token = invitation_token and accepted_at is null and expires_at > now()
  for update;

  if not found then
    raise exception 'Einladung ist ungültig oder abgelaufen';
  end if;
  if invitation.email <> current_email then
    raise exception 'Diese Einladung gehört zu einer anderen E-Mail-Adresse';
  end if;

  insert into public.boat_memberships (boat_id, user_id, role)
  values (invitation.boat_id, auth.uid(), invitation.role)
  on conflict (boat_id, user_id) do update set role = excluded.role;

  update public.boat_invitations set accepted_at = now() where id = invitation.id;
  return invitation.boat_id;
end;
$$;

alter table public.profiles enable row level security;
alter table public.boats enable row level security;
alter table public.boat_memberships enable row level security;
alter table public.boat_invitations enable row level security;
alter table public.trips enable row level security;
alter table public.costs enable row level security;

create policy "Profiles are visible to the same crew"
on public.profiles for select to authenticated
using (public.can_view_profile(id));
create policy "Users can update their profile"
on public.profiles for update to authenticated
using (id = auth.uid()) with check (id = auth.uid());

create policy "Crew can read their boats"
on public.boats for select to authenticated
using (public.is_boat_member(id));
create policy "Owners can update their boats"
on public.boats for update to authenticated
using (public.is_boat_owner(id)) with check (public.is_boat_owner(id));
create policy "Owners can delete their boats"
on public.boats for delete to authenticated
using (public.is_boat_owner(id));

create policy "Crew can read memberships"
on public.boat_memberships for select to authenticated
using (public.is_boat_member(boat_id));
create policy "Owners can remove crew"
on public.boat_memberships for delete to authenticated
using (public.is_boat_owner(boat_id) or user_id = auth.uid());

create policy "Crew can read their invitations"
on public.boat_invitations for select to authenticated
using (public.is_boat_owner(boat_id) or email = lower(coalesce(auth.jwt() ->> 'email', '')));
create policy "Owners can invite crew"
on public.boat_invitations for insert to authenticated
with check (public.is_boat_owner(boat_id) and invited_by = auth.uid());
create policy "Owners can revoke invitations"
on public.boat_invitations for delete to authenticated
using (public.is_boat_owner(boat_id));

create policy "Crew can read trips"
on public.trips for select to authenticated
using (public.is_boat_member(boat_id));
create policy "Crew can create trips"
on public.trips for insert to authenticated
with check (public.is_boat_member(boat_id) and created_by = auth.uid());
create policy "Crew can update trips"
on public.trips for update to authenticated
using (public.is_boat_member(boat_id)) with check (public.is_boat_member(boat_id));
create policy "Crew can delete trips"
on public.trips for delete to authenticated
using (public.is_boat_member(boat_id));

create policy "Crew can read costs"
on public.costs for select to authenticated
using (public.is_boat_member(boat_id));
create policy "Crew can create costs"
on public.costs for insert to authenticated
with check (public.is_boat_member(boat_id) and created_by = auth.uid());
create policy "Crew can update costs"
on public.costs for update to authenticated
using (public.is_boat_member(boat_id)) with check (public.is_boat_member(boat_id));
create policy "Crew can delete costs"
on public.costs for delete to authenticated
using (public.is_boat_member(boat_id));

grant usage on schema public to anon, authenticated;
grant select, update on public.profiles to authenticated;
grant select, update, delete on public.boats to authenticated;
grant select, delete on public.boat_memberships to authenticated;
grant select, insert, delete on public.boat_invitations to authenticated;
grant select, insert, update, delete on public.trips to authenticated;
grant select, insert, update, delete on public.costs to authenticated;
grant execute on function public.create_boat(text) to authenticated;
grant execute on function public.accept_boat_invitation(uuid) to authenticated;


-- =============================================================================
-- Beginn: 202611170002_protect_boat_owners.sql
-- =============================================================================
-- Ein Owner kann nicht versehentlich seine letzte Owner-Mitgliedschaft löschen.
-- Crewmitglieder dürfen weiterhin selbst austreten; Owner dürfen Crew entfernen.

drop policy "Owners can remove crew" on public.boat_memberships;

create policy "Owners can remove crew and crew can leave"
on public.boat_memberships for delete to authenticated
using (
  (public.is_boat_owner(boat_id) and role = 'crew')
  or (user_id = auth.uid() and role = 'crew')
);


-- =============================================================================
-- Beginn: 202611170003_active_trips.sql
-- =============================================================================
-- A running trip is stored separately until the crew completes the log entry.
-- This keeps the start time available after the browser is suspended or closed.
create table public.active_trips (
  boat_id uuid primary key references public.boats(id) on delete cascade,
  started_at timestamptz not null default now(),
  started_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now()
);

alter table public.active_trips enable row level security;

create policy "Crew can read active trips"
on public.active_trips for select to authenticated
using (public.is_boat_member(boat_id));

create policy "Crew can start active trips"
on public.active_trips for insert to authenticated
with check (public.is_boat_member(boat_id) and started_by = auth.uid());

create policy "Crew can clear active trips"
on public.active_trips for delete to authenticated
using (public.is_boat_member(boat_id));

grant select, insert, delete on public.active_trips to authenticated;


-- =============================================================================
-- Beginn: 202611170004_boat_weather_location.sql
-- =============================================================================
alter table public.boats
  add column weather_location text not null default 'Hergiswil NW, Schweiz',
  add column weather_lat numeric(8, 5) not null default 46.98515,
  add column weather_lon numeric(8, 5) not null default 8.30956;


-- =============================================================================
-- Beginn: 202611170005_reset_boat_data.sql
-- =============================================================================
create or replace function public.reset_boat_data(target_boat_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän kann das Logbuch löschen.';
  end if;

  delete from public.active_trips where boat_id = target_boat_id;
  delete from public.trips where boat_id = target_boat_id;
  delete from public.costs where boat_id = target_boat_id;
end;
$$;

grant execute on function public.reset_boat_data(uuid) to authenticated;


-- =============================================================================
-- Beginn: 202611170006_import_boat_backup.sql
-- =============================================================================
-- Importiert eine Excel-Sicherung atomar. Nur der Kapitän eines Boots darf
-- diese Funktion aufrufen; die Daten werden dem aktuellen Benutzer zugeordnet.

create or replace function public.import_boat_backup(
  target_boat_id uuid,
  trip_rows jsonb,
  cost_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  trip_count integer := 0;
  cost_count integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän darf eine Sicherung importieren';
  end if;

  if coalesce(jsonb_typeof(trip_rows), '') <> 'array'
     or coalesce(jsonb_typeof(cost_rows), '') <> 'array' then
    raise exception 'Importdaten müssen Listen von Ausflügen und Kosten enthalten';
  end if;

  trip_count := jsonb_array_length(trip_rows);
  cost_count := jsonb_array_length(cost_rows);
  if trip_count > 1000 or cost_count > 1000 then
    raise exception 'Eine Sicherung darf höchstens 1000 Ausflüge und 1000 Kosten enthalten';
  end if;

  insert into public.trips (
    boat_id, start_at, end_at, engine_start, engine_end, wine_bottles,
    remarks, weather, temperature_c, wind_kmh, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'start_at')::timestamptz,
    (entry.value ->> 'end_at')::timestamptz,
    (entry.value ->> 'engine_start')::numeric,
    (entry.value ->> 'engine_end')::numeric,
    coalesce(nullif(entry.value ->> 'wine_bottles', '')::integer, 0),
    coalesce(nullif(entry.value ->> 'remarks', ''), ''),
    nullif(entry.value ->> 'weather', ''),
    nullif(entry.value ->> 'temperature_c', '')::numeric,
    nullif(entry.value ->> 'wind_kmh', '')::numeric,
    auth.uid()
  from jsonb_array_elements(trip_rows) as entry(value);

  insert into public.costs (
    boat_id, cost_date, category, description, amount_chf, litres,
    price_per_litre, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'cost_date')::date,
    (entry.value ->> 'category')::public.cost_category,
    coalesce(nullif(entry.value ->> 'description', ''), ''),
    (entry.value ->> 'amount_chf')::numeric,
    nullif(entry.value ->> 'litres', '')::numeric,
    nullif(entry.value ->> 'price_per_litre', '')::numeric,
    auth.uid()
  from jsonb_array_elements(cost_rows) as entry(value);

  return jsonb_build_object('trips', trip_count, 'costs', cost_count);
end;
$$;

revoke all on function public.import_boat_backup(uuid, jsonb, jsonb) from public;
grant execute on function public.import_boat_backup(uuid, jsonb, jsonb) to authenticated;


-- =============================================================================
-- Beginn: 202611180001_rename_benzin_to_treibstoff.sql
-- =============================================================================
-- Im heutigen Grundschema heisst der Wert bereits "Treibstoff". Diese
-- Kompatibilitätsprüfung hält das Komplett-Setup auch dann lauffähig, wenn
-- eine ältere Grundschema-Version noch "Benzin" verwendet.
do $$
begin
  if exists (
    select 1 from pg_enum
    where enumtypid = 'public.cost_category'::regtype and enumlabel = 'Benzin'
  ) then
    alter type public.cost_category rename value 'Benzin' to 'Treibstoff';
  end if;
end;
$$;


-- =============================================================================
-- Beginn: 202611200001_add_trip_water_temperature.sql
-- =============================================================================
-- Wassertemperatur wird getrennt von der Lufttemperatur eines Ausflugs gespeichert.
alter table public.trips
  add column water_temperature_c numeric(5, 1);

-- Excel-Sicherungen dürfen die neue Spalte ebenfalls wiederherstellen.
create or replace function public.import_boat_backup(
  target_boat_id uuid,
  trip_rows jsonb,
  cost_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  trip_count integer := 0;
  cost_count integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän darf eine Sicherung importieren';
  end if;

  if coalesce(jsonb_typeof(trip_rows), '') <> 'array'
     or coalesce(jsonb_typeof(cost_rows), '') <> 'array' then
    raise exception 'Importdaten müssen Listen von Ausflügen und Kosten enthalten';
  end if;

  trip_count := jsonb_array_length(trip_rows);
  cost_count := jsonb_array_length(cost_rows);
  if trip_count > 1000 or cost_count > 1000 then
    raise exception 'Eine Sicherung darf höchstens 1000 Ausflüge und 1000 Kosten enthalten';
  end if;

  insert into public.trips (
    boat_id, start_at, end_at, engine_start, engine_end, wine_bottles,
    remarks, weather, temperature_c, water_temperature_c, wind_kmh, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'start_at')::timestamptz,
    (entry.value ->> 'end_at')::timestamptz,
    (entry.value ->> 'engine_start')::numeric,
    (entry.value ->> 'engine_end')::numeric,
    coalesce(nullif(entry.value ->> 'wine_bottles', '')::integer, 0),
    coalesce(nullif(entry.value ->> 'remarks', ''), ''),
    nullif(entry.value ->> 'weather', ''),
    nullif(entry.value ->> 'temperature_c', '')::numeric,
    nullif(entry.value ->> 'water_temperature_c', '')::numeric,
    nullif(entry.value ->> 'wind_kmh', '')::numeric,
    auth.uid()
  from jsonb_array_elements(trip_rows) as entry(value);

  insert into public.costs (
    boat_id, cost_date, category, description, amount_chf, litres,
    price_per_litre, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'cost_date')::date,
    (entry.value ->> 'category')::public.cost_category,
    coalesce(nullif(entry.value ->> 'description', ''), ''),
    (entry.value ->> 'amount_chf')::numeric,
    nullif(entry.value ->> 'litres', '')::numeric,
    nullif(entry.value ->> 'price_per_litre', '')::numeric,
    auth.uid()
  from jsonb_array_elements(cost_rows) as entry(value);

  return jsonb_build_object('trips', trip_count, 'costs', cost_count);
end;
$$;

revoke all on function public.import_boat_backup(uuid, jsonb, jsonb) from public;
grant execute on function public.import_boat_backup(uuid, jsonb, jsonb) to authenticated;


-- =============================================================================
-- Beginn: 202611200002_add_dashboard_preferences.sql
-- =============================================================================
-- Persönliche Dashboard-Auswahl. Die Einstellung gehört zum Benutzer und ist
-- damit auf allen Geräten und für alle Bootszugehörigkeiten verfügbar.

alter table public.profiles
  add column if not exists dashboard_metrics jsonb not null default '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal"]'::jsonb;

comment on column public.profiles.dashboard_metrics is
  'Vom Benutzer gewählte Kennzahlen für das Dashboard.';


-- =============================================================================
-- Beginn: 202611200003_add_cost_sharing.sql
-- =============================================================================
-- Kosten teilen für Bootsgemeinschaften.
-- Die Kostenbeteiligten werden pro Boot festgelegt. Bei einer geteilten
-- Ausgabe wird der Zahler sowie der eingefrorene Anteil jeder Person erfasst.

alter table public.costs
  add column if not exists paid_by uuid references public.profiles(id) on delete restrict;

create table if not exists public.boat_cost_participants (
  boat_id uuid not null references public.boats(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (boat_id, user_id)
);

create table if not exists public.cost_shares (
  cost_id uuid not null references public.costs(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete restrict,
  share_amount numeric(12, 4) not null check (share_amount >= 0),
  primary key (cost_id, user_id)
);

create table if not exists public.cost_settlements (
  id uuid primary key default gen_random_uuid(),
  boat_id uuid not null references public.boats(id) on delete cascade,
  settlement_date date not null,
  from_user_id uuid not null references public.profiles(id) on delete restrict,
  to_user_id uuid not null references public.profiles(id) on delete restrict,
  amount_chf numeric(12, 2) not null check (amount_chf > 0),
  note text not null default '',
  created_by uuid not null references public.profiles(id) on delete restrict,
  created_at timestamptz not null default now(),
  check (from_user_id <> to_user_id)
);

create index if not exists cost_settlements_boat_date_idx
  on public.cost_settlements (boat_id, settlement_date desc);

create or replace function public.validate_boat_cost_participant()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (
    select 1 from public.boat_memberships
    where boat_id = new.boat_id and user_id = new.user_id
  ) then
    raise exception 'Kostenbeteiligte müssen Mitglied dieses Boots sein.';
  end if;
  return new;
end;
$$;

drop trigger if exists boat_cost_participants_validate_member on public.boat_cost_participants;
create trigger boat_cost_participants_validate_member
before insert or update of boat_id, user_id on public.boat_cost_participants
for each row execute function public.validate_boat_cost_participant();

create or replace function public.validate_cost_paid_by()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  if new.paid_by is not null and not exists (
    select 1 from public.boat_cost_participants
    where boat_id = new.boat_id and user_id = new.paid_by
  ) then
    raise exception 'Die zahlende Person muss als Kostenbeteiligte dieses Boots hinterlegt sein.';
  end if;
  return new;
end;
$$;

drop trigger if exists costs_validate_paid_by on public.costs;
create trigger costs_validate_paid_by
before insert or update of boat_id, paid_by on public.costs
for each row execute function public.validate_cost_paid_by();

create or replace function public.validate_cost_share()
returns trigger
language plpgsql
security definer set search_path = public
as $$
declare
  target_boat_id uuid;
begin
  select boat_id into target_boat_id from public.costs where id = new.cost_id;
  if target_boat_id is null or not exists (
    select 1 from public.boat_cost_participants
    where boat_id = target_boat_id and user_id = new.user_id
  ) then
    raise exception 'Kostenanteile dürfen nur für Kostenbeteiligte dieses Boots erfasst werden.';
  end if;
  return new;
end;
$$;

drop trigger if exists cost_shares_validate_participant on public.cost_shares;
create trigger cost_shares_validate_participant
before insert or update of cost_id, user_id on public.cost_shares
for each row execute function public.validate_cost_share();

create or replace function public.validate_cost_settlement()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (
    select 1 from public.boat_cost_participants
    where boat_id = new.boat_id and user_id = new.from_user_id
  ) or not exists (
    select 1 from public.boat_cost_participants
    where boat_id = new.boat_id and user_id = new.to_user_id
  ) then
    raise exception 'Ausgleichszahlungen sind nur zwischen Kostenbeteiligten möglich.';
  end if;
  return new;
end;
$$;

drop trigger if exists cost_settlements_validate_participants on public.cost_settlements;
create trigger cost_settlements_validate_participants
before insert or update of boat_id, from_user_id, to_user_id on public.cost_settlements
for each row execute function public.validate_cost_settlement();

alter table public.boat_cost_participants enable row level security;
alter table public.cost_shares enable row level security;
alter table public.cost_settlements enable row level security;

create policy "Crew can read cost participants"
on public.boat_cost_participants for select to authenticated
using (public.is_boat_member(boat_id));
create policy "Owners can manage cost participants"
on public.boat_cost_participants for insert to authenticated
with check (public.is_boat_owner(boat_id));
create policy "Owners can remove cost participants"
on public.boat_cost_participants for delete to authenticated
using (public.is_boat_owner(boat_id));

create policy "Crew can read cost shares"
on public.cost_shares for select to authenticated
using (exists (select 1 from public.costs where costs.id = cost_id and public.is_boat_member(costs.boat_id)));
create policy "Crew can manage cost shares"
on public.cost_shares for insert to authenticated
with check (exists (select 1 from public.costs where costs.id = cost_id and public.is_boat_member(costs.boat_id)));
create policy "Crew can update cost shares"
on public.cost_shares for update to authenticated
using (exists (select 1 from public.costs where costs.id = cost_id and public.is_boat_member(costs.boat_id)))
with check (exists (select 1 from public.costs where costs.id = cost_id and public.is_boat_member(costs.boat_id)));
create policy "Crew can delete cost shares"
on public.cost_shares for delete to authenticated
using (exists (select 1 from public.costs where costs.id = cost_id and public.is_boat_member(costs.boat_id)));

create policy "Crew can read settlements"
on public.cost_settlements for select to authenticated
using (public.is_boat_member(boat_id));
create policy "Crew can create settlements"
on public.cost_settlements for insert to authenticated
with check (public.is_boat_member(boat_id) and created_by = auth.uid());
create policy "Crew can update settlements"
on public.cost_settlements for update to authenticated
using (public.is_boat_member(boat_id)) with check (public.is_boat_member(boat_id));
create policy "Crew can delete settlements"
on public.cost_settlements for delete to authenticated
using (public.is_boat_member(boat_id));

grant select, insert, delete on public.boat_cost_participants to authenticated;
grant select, insert, update, delete on public.cost_shares to authenticated;
grant select, insert, update, delete on public.cost_settlements to authenticated;


-- =============================================================================
-- Beginn: 202611200004_import_full_cost_backup.sql
-- =============================================================================
-- Vollständiger Excel-Backup-Import inklusive Kostenaufteilung.
-- Personen werden ausschliesslich über ihre E-Mail-Adresse zugeordnet und
-- müssen beim Zielboot bereits als Mitglied vorhanden sein.

create or replace function public.import_boat_backup_full(
  target_boat_id uuid,
  trip_rows jsonb,
  cost_rows jsonb,
  participant_rows jsonb,
  share_rows jsonb,
  settlement_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  entry jsonb;
  source_cost_id text;
  email_address text;
  payer_id uuid;
  person_id uuid;
  imported_cost_id uuid;
  trip_count integer := 0;
  cost_count integer := 0;
  participant_count integer := 0;
  share_count integer := 0;
  settlement_count integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän darf eine Sicherung importieren';
  end if;

  if coalesce(jsonb_typeof(trip_rows), '') <> 'array'
     or coalesce(jsonb_typeof(cost_rows), '') <> 'array'
     or coalesce(jsonb_typeof(participant_rows), '') <> 'array'
     or coalesce(jsonb_typeof(share_rows), '') <> 'array'
     or coalesce(jsonb_typeof(settlement_rows), '') <> 'array' then
    raise exception 'Importdaten müssen Listen enthalten';
  end if;

  trip_count := jsonb_array_length(trip_rows);
  cost_count := jsonb_array_length(cost_rows);
  participant_count := jsonb_array_length(participant_rows);
  share_count := jsonb_array_length(share_rows);
  settlement_count := jsonb_array_length(settlement_rows);
  if trip_count > 1000 or cost_count > 1000 or participant_count > 100 or share_count > 10000 or settlement_count > 5000 then
    raise exception 'Die Sicherung ist zu gross';
  end if;

  create temporary table if not exists import_backup_users (
    email text primary key,
    user_id uuid not null
  ) on commit drop;
  truncate import_backup_users;
  create temporary table if not exists import_backup_required_participants (
    user_id uuid primary key
  ) on commit drop;
  truncate import_backup_required_participants;
  create temporary table if not exists import_backup_configured_participants (
    user_id uuid primary key
  ) on commit drop;
  truncate import_backup_configured_participants;
  create temporary table if not exists import_backup_existing_participants (
    user_id uuid primary key
  ) on commit drop;
  truncate import_backup_existing_participants;
  create temporary table if not exists import_backup_cost_map (
    source_cost_id text primary key,
    cost_id uuid not null
  ) on commit drop;
  truncate import_backup_cost_map;

  insert into import_backup_existing_participants (user_id)
  select user_id from public.boat_cost_participants where boat_id = target_boat_id;

  -- Jede referenzierte E-Mail muss zu einem bestehenden Bootsmitglied gehören.
  for entry in select value from jsonb_array_elements(participant_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'email', '')));
    if email_address = '' then raise exception 'Kostenbeteiligte ohne E-Mail-Adresse können nicht importiert werden'; end if;
    select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
    if person_id is null then raise exception 'Die Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
    insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
    insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
    insert into import_backup_configured_participants (user_id) values (person_id) on conflict do nothing;
  end loop;

  for entry in select value from jsonb_array_elements(cost_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'paid_by_email', '')));
    if email_address <> '' then
      select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
      if person_id is null then raise exception 'Die zahlende Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
      insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
      insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
    end if;
  end loop;

  for entry in select value from jsonb_array_elements(share_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'user_email', '')));
    if email_address = '' then raise exception 'Kostenanteil ohne E-Mail-Adresse kann nicht importiert werden'; end if;
    select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
    if person_id is null then raise exception 'Die beteiligte Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
    insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
    insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
  end loop;

  for entry in select value from jsonb_array_elements(settlement_rows) loop
    foreach email_address in array array[lower(trim(coalesce(entry ->> 'from_email', ''))), lower(trim(coalesce(entry ->> 'to_email', '')))] loop
      if email_address = '' then raise exception 'Ausgleichszahlung ohne E-Mail-Adresse kann nicht importiert werden'; end if;
      select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
      if person_id is null then raise exception 'Die Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
      insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
      insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
    end loop;
  end loop;

  -- Temporär auch historische Beteiligte zulassen, damit ihre eingefrorenen
  -- Anteile die Validierung passieren. Nach dem Import wird die aktuelle
  -- Konfiguration wieder auf die exportierte Liste zurückgeführt.
  insert into public.boat_cost_participants (boat_id, user_id)
  select target_boat_id, user_id from import_backup_required_participants
  on conflict do nothing;

  insert into public.trips (
    boat_id, start_at, end_at, engine_start, engine_end, wine_bottles,
    remarks, weather, temperature_c, water_temperature_c, wind_kmh, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'start_at')::timestamptz,
    (entry.value ->> 'end_at')::timestamptz,
    (entry.value ->> 'engine_start')::numeric,
    (entry.value ->> 'engine_end')::numeric,
    coalesce(nullif(entry.value ->> 'wine_bottles', '')::integer, 0),
    coalesce(nullif(entry.value ->> 'remarks', ''), ''),
    nullif(entry.value ->> 'weather', ''),
    nullif(entry.value ->> 'temperature_c', '')::numeric,
    nullif(entry.value ->> 'water_temperature_c', '')::numeric,
    nullif(entry.value ->> 'wind_kmh', '')::numeric,
    auth.uid()
  from jsonb_array_elements(trip_rows) as entry(value);

  for entry in select value from jsonb_array_elements(cost_rows) loop
    source_cost_id := trim(coalesce(entry ->> 'source_cost_id', ''));
    if source_cost_id = '' then raise exception 'Jeder Kostenposten benötigt eine Backup-Kosten-ID'; end if;
    if exists (select 1 from import_backup_cost_map where import_backup_cost_map.source_cost_id = source_cost_id) then
      raise exception 'Die Backup-Kosten-ID % kommt mehrfach vor', source_cost_id;
    end if;
    email_address := lower(trim(coalesce(entry ->> 'paid_by_email', '')));
    payer_id := null;
    if email_address <> '' then
      select user_id into payer_id from import_backup_users where email = email_address;
    end if;
    insert into public.costs (
      boat_id, cost_date, category, description, amount_chf, litres,
      price_per_litre, paid_by, created_by
    ) values (
      target_boat_id,
      (entry ->> 'cost_date')::date,
      (entry ->> 'category')::public.cost_category,
      coalesce(nullif(entry ->> 'description', ''), ''),
      (entry ->> 'amount_chf')::numeric,
      nullif(entry ->> 'litres', '')::numeric,
      nullif(entry ->> 'price_per_litre', '')::numeric,
      payer_id,
      auth.uid()
    ) returning id into imported_cost_id;
    insert into import_backup_cost_map (source_cost_id, cost_id) values (source_cost_id, imported_cost_id);
  end loop;

  for entry in select value from jsonb_array_elements(share_rows) loop
    source_cost_id := trim(coalesce(entry ->> 'source_cost_id', ''));
    select cost_id into imported_cost_id from import_backup_cost_map where import_backup_cost_map.source_cost_id = source_cost_id;
    if imported_cost_id is null then raise exception 'Kostenanteil verweist auf unbekannte Backup-Kosten-ID %', source_cost_id; end if;
    email_address := lower(trim(coalesce(entry ->> 'user_email', '')));
    select user_id into person_id from import_backup_users where email = email_address;
    insert into public.cost_shares (cost_id, user_id, share_amount)
    values (imported_cost_id, person_id, (entry ->> 'share_amount')::numeric);
  end loop;

  for entry in select value from jsonb_array_elements(settlement_rows) loop
    select user_id into person_id from import_backup_users where email = lower(trim(entry ->> 'from_email'));
    select user_id into payer_id from import_backup_users where email = lower(trim(entry ->> 'to_email'));
    insert into public.cost_settlements (boat_id, settlement_date, from_user_id, to_user_id, amount_chf, note, created_by)
    values (
      target_boat_id,
      (entry ->> 'settlement_date')::date,
      person_id,
      payer_id,
      (entry ->> 'amount_chf')::numeric,
      coalesce(nullif(entry ->> 'note', ''), ''),
      auth.uid()
    );
  end loop;

  -- Personen, die nur für historische Anteile kurz benötigt wurden, bleiben
  -- nicht automatisch als aktuelle Kostenbeteiligte aktiviert.
  delete from public.boat_cost_participants participant
  using import_backup_required_participants required
  where participant.boat_id = target_boat_id
    and participant.user_id = required.user_id
    and not exists (select 1 from import_backup_configured_participants configured where configured.user_id = participant.user_id)
    and not exists (select 1 from import_backup_existing_participants existing where existing.user_id = participant.user_id);

  return jsonb_build_object(
    'trips', trip_count,
    'costs', cost_count,
    'participants', participant_count,
    'shares', share_count,
    'settlements', settlement_count
  );
end;
$$;

revoke all on function public.import_boat_backup_full(uuid, jsonb, jsonb, jsonb, jsonb, jsonb) from public;
grant execute on function public.import_boat_backup_full(uuid, jsonb, jsonb, jsonb, jsonb, jsonb) to authenticated;

-- Beim Zurücksetzen gehören auch bereits gebuchte Ausgleichszahlungen zu den
-- Kostendaten. Kostenanteile werden über die Kosten selbst automatisch gelöscht.
create or replace function public.reset_boat_data(target_boat_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän kann das Logbuch löschen.';
  end if;

  delete from public.active_trips where boat_id = target_boat_id;
  delete from public.trips where boat_id = target_boat_id;
  delete from public.cost_settlements where boat_id = target_boat_id;
  delete from public.costs where boat_id = target_boat_id;
end;
$$;

grant execute on function public.reset_boat_data(uuid) to authenticated;


-- =============================================================================
-- Beginn: 202611210001_delete_boat_year_data.sql
-- =============================================================================
-- Der Kapitän kann Daten eines einzelnen Kalenderjahres löschen.
-- Kostenanteile werden beim Löschen der Kosten automatisch entfernt.

create or replace function public.delete_boat_year_data(
  target_boat_id uuid,
  target_year integer
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän kann Logbuchdaten löschen.';
  end if;

  if target_year < 1900 or target_year > 2200 then
    raise exception 'Ungültiges Jahr';
  end if;

  delete from public.active_trips
  where boat_id = target_boat_id
    and extract(year from started_at at time zone 'Europe/Zurich') = target_year;

  delete from public.trips
  where boat_id = target_boat_id
    and extract(year from start_at at time zone 'Europe/Zurich') = target_year;

  delete from public.cost_settlements
  where boat_id = target_boat_id
    and extract(year from settlement_date) = target_year;

  delete from public.costs
  where boat_id = target_boat_id
    and extract(year from cost_date) = target_year;
end;
$$;

grant execute on function public.delete_boat_year_data(uuid, integer) to authenticated;


-- =============================================================================
-- Beginn: 202611210002_add_boat_water_lake.sql
-- =============================================================================
-- Der See bestimmt ausschliesslich die automatisch vorgeschlagene Wassertemperatur.
-- Wetterort und See sind bewusst getrennt konfigurierbar.
alter table public.boats
  add column water_lake text not null default 'lucernekreuztrichterandvitznauerbecken'
  check (water_lake in (
    'lucernekreuztrichterandvitznauerbecken',
    'zug',
    'walensee',
    'upperzurich',
    'lowerzurich',
    'thun',
    'brienz',
    'upperconstance',
    'lowerconstance',
    'geneva',
    'maggiore',
    'upperlugano',
    'lowerlugano'
  ));


-- =============================================================================
-- Beginn: 202611260001_add_profile_locale.sql
-- =============================================================================
alter table public.profiles
  add column locale text not null default 'de'
  check (locale in ('de', 'en'));


-- =============================================================================
-- Beginn: 202612220001_add_boat_reservations.sql
-- =============================================================================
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


-- =============================================================================
-- Beginn: 202612220002_backup_and_delete_reservations.sql
-- =============================================================================
-- Reservierungen werden in Excel-Sicherungen mitgeführt und beim Zurücksetzen
-- der Bootsdaten ebenso behandelt wie Ausflüge und Kosten.

create or replace function public.import_boat_backup_with_reservations(
  target_boat_id uuid,
  trip_rows jsonb,
  cost_rows jsonb,
  participant_rows jsonb,
  share_rows jsonb,
  settlement_rows jsonb,
  reservation_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  entry jsonb;
  email_address text;
  person_id uuid;
  start_time timestamptz;
  end_time timestamptz;
  imported_backup jsonb;
  reservation_count integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän darf eine Sicherung importieren';
  end if;

  if coalesce(jsonb_typeof(reservation_rows), '') <> 'array' then
    raise exception 'Reservierungen müssen als Liste übergeben werden';
  end if;
  if coalesce(jsonb_typeof(trip_rows), '') <> 'array'
     or coalesce(jsonb_typeof(cost_rows), '') <> 'array'
     or coalesce(jsonb_typeof(participant_rows), '') <> 'array'
     or coalesce(jsonb_typeof(share_rows), '') <> 'array'
     or coalesce(jsonb_typeof(settlement_rows), '') <> 'array' then
    raise exception 'Importdaten müssen Listen enthalten';
  end if;

  reservation_count := jsonb_array_length(reservation_rows);
  if reservation_count > 1000 then
    raise exception 'Eine Sicherung darf höchstens 1000 Reservierungen enthalten';
  end if;

  -- Vor dem eigentlichen Import jede Reservierung und ihre Person prüfen. So
  -- wird bei einem Fehler die gesamte Sicherung atomar zurückgewiesen.
  for entry in select value from jsonb_array_elements(reservation_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'reserved_by_email', '')));
    if email_address = '' then
      raise exception 'Reservierung ohne E-Mail-Adresse der reservierenden Person';
    end if;

    select p.id into person_id
    from public.profiles p
    join public.boat_memberships m on m.user_id = p.id
    where m.boat_id = target_boat_id and lower(p.email) = email_address;
    if person_id is null then
      raise exception 'Die reservierende Person % muss vor dem Import Crewmitglied dieses Boots sein', email_address;
    end if;

    start_time := (entry ->> 'start_at')::timestamptz;
    end_time := (entry ->> 'end_at')::timestamptz;
    if end_time <= start_time then
      raise exception 'Das Ende einer Reservierung muss nach ihrem Start liegen';
    end if;
    if char_length(coalesce(entry ->> 'note', '')) > 250 then
      raise exception 'Eine Reservierungsbemerkung darf höchstens 250 Zeichen enthalten';
    end if;
    perform (entry ->> 'all_day')::boolean;
  end loop;

  -- Ältere Sicherungen ohne Kostenaufteilung bleiben importierbar.
  if jsonb_array_length(participant_rows) = 0
     and jsonb_array_length(share_rows) = 0
     and jsonb_array_length(settlement_rows) = 0
     and not exists (
       select 1 from jsonb_array_elements(cost_rows) as cost(value)
       where trim(coalesce(cost.value ->> 'source_cost_id', '')) <> ''
     ) then
    imported_backup := public.import_boat_backup(target_boat_id, trip_rows, cost_rows);
  else
    imported_backup := public.import_boat_backup_full(
      target_boat_id, trip_rows, cost_rows, participant_rows, share_rows, settlement_rows
    );
  end if;

  for entry in select value from jsonb_array_elements(reservation_rows) loop
    select p.id into person_id
    from public.profiles p
    join public.boat_memberships m on m.user_id = p.id
    where m.boat_id = target_boat_id
      and lower(p.email) = lower(trim(entry ->> 'reserved_by_email'));

    insert into public.boat_reservations (
      boat_id, reserved_by, start_at, end_at, all_day, note
    ) values (
      target_boat_id,
      person_id,
      (entry ->> 'start_at')::timestamptz,
      (entry ->> 'end_at')::timestamptz,
      (entry ->> 'all_day')::boolean,
      coalesce(nullif(entry ->> 'note', ''), '')
    );
  end loop;

  return imported_backup || jsonb_build_object('reservations', reservation_count);
end;
$$;

revoke all on function public.import_boat_backup_with_reservations(uuid, jsonb, jsonb, jsonb, jsonb, jsonb, jsonb) from public;
grant execute on function public.import_boat_backup_with_reservations(uuid, jsonb, jsonb, jsonb, jsonb, jsonb, jsonb) to authenticated;

create or replace function public.reset_boat_data(target_boat_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän kann das Logbuch löschen.';
  end if;

  delete from public.active_trips where boat_id = target_boat_id;
  delete from public.trips where boat_id = target_boat_id;
  delete from public.cost_settlements where boat_id = target_boat_id;
  delete from public.costs where boat_id = target_boat_id;
  delete from public.boat_reservations where boat_id = target_boat_id;
end;
$$;

grant execute on function public.reset_boat_data(uuid) to authenticated;

create or replace function public.delete_boat_year_data(
  target_boat_id uuid,
  target_year integer
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän kann Logbuchdaten löschen.';
  end if;

  if target_year < 1900 or target_year > 2200 then
    raise exception 'Ungültiges Jahr';
  end if;

  delete from public.active_trips
  where boat_id = target_boat_id
    and extract(year from started_at at time zone 'Europe/Zurich') = target_year;

  delete from public.trips
  where boat_id = target_boat_id
    and extract(year from start_at at time zone 'Europe/Zurich') = target_year;

  delete from public.cost_settlements
  where boat_id = target_boat_id
    and extract(year from settlement_date) = target_year;

  delete from public.costs
  where boat_id = target_boat_id
    and extract(year from cost_date) = target_year;

  delete from public.boat_reservations
  where boat_id = target_boat_id
    and extract(year from start_at at time zone 'Europe/Zurich') = target_year;
end;
$$;

grant execute on function public.delete_boat_year_data(uuid, integer) to authenticated;


-- =============================================================================
-- Beginn: 202612220003_realtime_boat_reservations.sql
-- =============================================================================
-- Offene Kalender auf anderen Geräten erhalten Änderungen an Reservierungen
-- automatisch über Supabase Realtime. Die vorhandenen RLS-Regeln bestimmen,
-- welche Crewmitglieder Ereignisse ihres Boots empfangen dürfen.

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'boat_reservations'
  ) then
    alter publication supabase_realtime add table public.boat_reservations;
  end if;
end;
$$;


-- =============================================================================
-- Beginn: 202612230001_add_trip_skipper.sql
-- =============================================================================
-- Der Skipper eines Ausflugs wird als Crewmitglied gespeichert. Historische
-- Ausflüge bleiben bewusst ohne Skipper, weil diese Angabe nicht sicher
-- nachträglich ermittelt werden kann.

alter table public.trips
  add column skipper_id uuid references public.profiles(id) on delete restrict;

create index trips_boat_skipper_idx on public.trips (boat_id, skipper_id)
  where skipper_id is not null;

create or replace function public.validate_trip_skipper()
returns trigger
language plpgsql
set search_path = public
as $$
begin
  if new.skipper_id is not null and not exists (
    select 1 from public.boat_memberships
    where boat_id = new.boat_id and user_id = new.skipper_id
  ) then
    raise exception 'Der Skipper muss Crewmitglied dieses Boots sein';
  end if;
  return new;
end;
$$;

create trigger trips_validate_skipper
before insert or update of boat_id, skipper_id on public.trips
for each row execute function public.validate_trip_skipper();

-- Auch die ältere, schlanke Excel-Sicherung versteht nun die optionale
-- skipper_email-Angabe. Ohne die Spalte bleiben bisherige Sicherungen gültig.
create or replace function public.import_boat_backup(
  target_boat_id uuid,
  trip_rows jsonb,
  cost_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  entry jsonb;
  email_address text;
  person_id uuid;
  trip_count integer := 0;
  cost_count integer := 0;
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän darf eine Sicherung importieren';
  end if;

  if coalesce(jsonb_typeof(trip_rows), '') <> 'array'
     or coalesce(jsonb_typeof(cost_rows), '') <> 'array' then
    raise exception 'Importdaten müssen Listen von Ausflügen und Kosten enthalten';
  end if;

  trip_count := jsonb_array_length(trip_rows);
  cost_count := jsonb_array_length(cost_rows);
  if trip_count > 1000 or cost_count > 1000 then
    raise exception 'Eine Sicherung darf höchstens 1000 Ausflüge und 1000 Kosten enthalten';
  end if;

  -- Ein Skipper kann nur einem bereits vorhandenen Crewmitglied zugeordnet
  -- werden. Leere Angaben sind für ältere Sicherungen ausdrücklich erlaubt.
  for entry in select value from jsonb_array_elements(trip_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'skipper_email', '')));
    if email_address <> '' then
      select p.id into person_id
      from public.profiles p
      join public.boat_memberships m on m.user_id = p.id
      where m.boat_id = target_boat_id and lower(p.email) = email_address;
      if person_id is null then
        raise exception 'Der Skipper % muss vor dem Import Crewmitglied dieses Boots sein', email_address;
      end if;
    end if;
  end loop;

  insert into public.trips (
    boat_id, start_at, end_at, engine_start, engine_end, wine_bottles,
    remarks, weather, temperature_c, water_temperature_c, wind_kmh, skipper_id, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'start_at')::timestamptz,
    (entry.value ->> 'end_at')::timestamptz,
    (entry.value ->> 'engine_start')::numeric,
    (entry.value ->> 'engine_end')::numeric,
    coalesce(nullif(entry.value ->> 'wine_bottles', '')::integer, 0),
    coalesce(nullif(entry.value ->> 'remarks', ''), ''),
    nullif(entry.value ->> 'weather', ''),
    nullif(entry.value ->> 'temperature_c', '')::numeric,
    nullif(entry.value ->> 'water_temperature_c', '')::numeric,
    nullif(entry.value ->> 'wind_kmh', '')::numeric,
    (
      select p.id
      from public.profiles p
      join public.boat_memberships m on m.user_id = p.id
      where m.boat_id = target_boat_id
        and lower(p.email) = lower(trim(nullif(entry.value ->> 'skipper_email', '')))
    ),
    auth.uid()
  from jsonb_array_elements(trip_rows) as entry(value);

  insert into public.costs (
    boat_id, cost_date, category, description, amount_chf, litres,
    price_per_litre, created_by
  )
  select
    target_boat_id,
    (entry.value ->> 'cost_date')::date,
    (entry.value ->> 'category')::public.cost_category,
    coalesce(nullif(entry.value ->> 'description', ''), ''),
    (entry.value ->> 'amount_chf')::numeric,
    nullif(entry.value ->> 'litres', '')::numeric,
    nullif(entry.value ->> 'price_per_litre', '')::numeric,
    auth.uid()
  from jsonb_array_elements(cost_rows) as entry(value);

  return jsonb_build_object('trips', trip_count, 'costs', cost_count);
end;
$$;

revoke all on function public.import_boat_backup(uuid, jsonb, jsonb) from public;
grant execute on function public.import_boat_backup(uuid, jsonb, jsonb) to authenticated;

-- Die vollständige Sicherung (mit Kostenaufteilung) erhält die gleiche
-- Zuordnung. Die vorhandene Funktion wird mit der Skipper-Prüfung erweitert.
create or replace function public.import_boat_backup_full(
  target_boat_id uuid,
  trip_rows jsonb,
  cost_rows jsonb,
  participant_rows jsonb,
  share_rows jsonb,
  settlement_rows jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  entry jsonb;
  source_cost_id text;
  email_address text;
  payer_id uuid;
  person_id uuid;
  imported_cost_id uuid;
  trip_count integer := 0;
  cost_count integer := 0;
  participant_count integer := 0;
  share_count integer := 0;
  settlement_count integer := 0;
begin
  if auth.uid() is null then raise exception 'Anmeldung erforderlich'; end if;
  if not public.is_boat_owner(target_boat_id) then raise exception 'Nur der Kapitän darf eine Sicherung importieren'; end if;
  if coalesce(jsonb_typeof(trip_rows), '') <> 'array' or coalesce(jsonb_typeof(cost_rows), '') <> 'array' or coalesce(jsonb_typeof(participant_rows), '') <> 'array' or coalesce(jsonb_typeof(share_rows), '') <> 'array' or coalesce(jsonb_typeof(settlement_rows), '') <> 'array' then raise exception 'Importdaten müssen Listen enthalten'; end if;

  trip_count := jsonb_array_length(trip_rows); cost_count := jsonb_array_length(cost_rows); participant_count := jsonb_array_length(participant_rows); share_count := jsonb_array_length(share_rows); settlement_count := jsonb_array_length(settlement_rows);
  if trip_count > 1000 or cost_count > 1000 or participant_count > 100 or share_count > 10000 or settlement_count > 5000 then raise exception 'Die Sicherung ist zu gross'; end if;

  create temporary table if not exists import_backup_users (email text primary key, user_id uuid not null) on commit drop;
  truncate import_backup_users;
  create temporary table if not exists import_backup_required_participants (user_id uuid primary key) on commit drop;
  truncate import_backup_required_participants;
  create temporary table if not exists import_backup_configured_participants (user_id uuid primary key) on commit drop;
  truncate import_backup_configured_participants;
  create temporary table if not exists import_backup_existing_participants (user_id uuid primary key) on commit drop;
  truncate import_backup_existing_participants;
  create temporary table if not exists import_backup_cost_map (source_cost_id text primary key, cost_id uuid not null) on commit drop;
  truncate import_backup_cost_map;

  insert into import_backup_existing_participants (user_id) select user_id from public.boat_cost_participants where boat_id = target_boat_id;

  for entry in select value from jsonb_array_elements(trip_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'skipper_email', '')));
    if email_address <> '' then
      select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
      if person_id is null then raise exception 'Der Skipper % muss vor dem Import Crewmitglied dieses Boots sein', email_address; end if;
      insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
    end if;
  end loop;

  for entry in select value from jsonb_array_elements(participant_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'email', '')));
    if email_address = '' then raise exception 'Kostenbeteiligte ohne E-Mail-Adresse können nicht importiert werden'; end if;
    select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
    if person_id is null then raise exception 'Die Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
    insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
    insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
    insert into import_backup_configured_participants (user_id) values (person_id) on conflict do nothing;
  end loop;

  for entry in select value from jsonb_array_elements(cost_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'paid_by_email', '')));
    if email_address <> '' then
      select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
      if person_id is null then raise exception 'Die zahlende Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
      insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
      insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
    end if;
  end loop;

  for entry in select value from jsonb_array_elements(share_rows) loop
    email_address := lower(trim(coalesce(entry ->> 'user_email', '')));
    if email_address = '' then raise exception 'Kostenanteil ohne E-Mail-Adresse kann nicht importiert werden'; end if;
    select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
    if person_id is null then raise exception 'Die beteiligte Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
    insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
    insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
  end loop;

  for entry in select value from jsonb_array_elements(settlement_rows) loop
    foreach email_address in array array[lower(trim(coalesce(entry ->> 'from_email', ''))), lower(trim(coalesce(entry ->> 'to_email', '')))] loop
      if email_address = '' then raise exception 'Ausgleichszahlung ohne E-Mail-Adresse kann nicht importiert werden'; end if;
      select p.id into person_id from public.profiles p join public.boat_memberships m on m.user_id = p.id where m.boat_id = target_boat_id and lower(p.email) = email_address;
      if person_id is null then raise exception 'Die Person % muss vor dem Import als Crewmitglied dieses Boots hinterlegt sein', email_address; end if;
      insert into import_backup_users (email, user_id) values (email_address, person_id) on conflict (email) do nothing;
      insert into import_backup_required_participants (user_id) values (person_id) on conflict do nothing;
    end loop;
  end loop;

  insert into public.boat_cost_participants (boat_id, user_id) select target_boat_id, user_id from import_backup_required_participants on conflict do nothing;

  insert into public.trips (boat_id, start_at, end_at, engine_start, engine_end, wine_bottles, remarks, weather, temperature_c, water_temperature_c, wind_kmh, skipper_id, created_by)
  select target_boat_id, (entry.value ->> 'start_at')::timestamptz, (entry.value ->> 'end_at')::timestamptz, (entry.value ->> 'engine_start')::numeric, (entry.value ->> 'engine_end')::numeric, coalesce(nullif(entry.value ->> 'wine_bottles', '')::integer, 0), coalesce(nullif(entry.value ->> 'remarks', ''), ''), nullif(entry.value ->> 'weather', ''), nullif(entry.value ->> 'temperature_c', '')::numeric, nullif(entry.value ->> 'water_temperature_c', '')::numeric, nullif(entry.value ->> 'wind_kmh', '')::numeric, (select user_id from import_backup_users where email = lower(trim(nullif(entry.value ->> 'skipper_email', '')))), auth.uid()
  from jsonb_array_elements(trip_rows) as entry(value);

  for entry in select value from jsonb_array_elements(cost_rows) loop
    source_cost_id := trim(coalesce(entry ->> 'source_cost_id', ''));
    if source_cost_id = '' then raise exception 'Jeder Kostenposten benötigt eine Backup-Kosten-ID'; end if;
    if exists (select 1 from import_backup_cost_map where import_backup_cost_map.source_cost_id = source_cost_id) then raise exception 'Die Backup-Kosten-ID % kommt mehrfach vor', source_cost_id; end if;
    email_address := lower(trim(coalesce(entry ->> 'paid_by_email', ''))); payer_id := null;
    if email_address <> '' then select user_id into payer_id from import_backup_users where email = email_address; end if;
    insert into public.costs (boat_id, cost_date, category, description, amount_chf, litres, price_per_litre, paid_by, created_by)
    values (target_boat_id, (entry ->> 'cost_date')::date, (entry ->> 'category')::public.cost_category, coalesce(nullif(entry ->> 'description', ''), ''), (entry ->> 'amount_chf')::numeric, nullif(entry ->> 'litres', '')::numeric, nullif(entry ->> 'price_per_litre', '')::numeric, payer_id, auth.uid()) returning id into imported_cost_id;
    insert into import_backup_cost_map (source_cost_id, cost_id) values (source_cost_id, imported_cost_id);
  end loop;

  for entry in select value from jsonb_array_elements(share_rows) loop
    source_cost_id := trim(coalesce(entry ->> 'source_cost_id', ''));
    select cost_id into imported_cost_id from import_backup_cost_map where import_backup_cost_map.source_cost_id = source_cost_id;
    if imported_cost_id is null then raise exception 'Kostenanteil verweist auf unbekannte Backup-Kosten-ID %', source_cost_id; end if;
    email_address := lower(trim(coalesce(entry ->> 'user_email', ''))); select user_id into person_id from import_backup_users where email = email_address;
    insert into public.cost_shares (cost_id, user_id, share_amount) values (imported_cost_id, person_id, (entry ->> 'share_amount')::numeric);
  end loop;

  for entry in select value from jsonb_array_elements(settlement_rows) loop
    select user_id into person_id from import_backup_users where email = lower(trim(entry ->> 'from_email'));
    select user_id into payer_id from import_backup_users where email = lower(trim(entry ->> 'to_email'));
    insert into public.cost_settlements (boat_id, settlement_date, from_user_id, to_user_id, amount_chf, note, created_by)
    values (target_boat_id, (entry ->> 'settlement_date')::date, person_id, payer_id, (entry ->> 'amount_chf')::numeric, coalesce(nullif(entry ->> 'note', ''), ''), auth.uid());
  end loop;

  delete from public.boat_cost_participants participant using import_backup_required_participants required where participant.boat_id = target_boat_id and participant.user_id = required.user_id and not exists (select 1 from import_backup_configured_participants configured where configured.user_id = participant.user_id) and not exists (select 1 from import_backup_existing_participants existing where existing.user_id = participant.user_id);
  return jsonb_build_object('trips', trip_count, 'costs', cost_count, 'participants', participant_count, 'shares', share_count, 'settlements', settlement_count);
end;
$$;

revoke all on function public.import_boat_backup_full(uuid, jsonb, jsonb, jsonb, jsonb, jsonb) from public;
grant execute on function public.import_boat_backup_full(uuid, jsonb, jsonb, jsonb, jsonb, jsonb) to authenticated;


-- =============================================================================
-- Beginn: 202612230002_add_skipper_dashboard_metric.sql
-- =============================================================================
-- Die neue Skipper-Kachel wird für Personen ergänzt, die bisher die
-- unveränderte Standardauswahl verwenden. Individuelle Dashboard-Auswahlen
-- bleiben unverändert und können die Kachel in den Settings aktivieren.

alter table public.profiles
  alter column dashboard_metrics set default '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal", "skipperTrips"]'::jsonb;

update public.profiles
set dashboard_metrics = '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal", "skipperTrips"]'::jsonb
where dashboard_metrics = '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal"]'::jsonb;

-- =============================================================================
-- Beginn: 202612240001_add_boat_member_nicknames.sql
-- =============================================================================
-- Nicknames gehören zur jeweiligen Bootszugehörigkeit, damit ein Mitglied bei
-- verschiedenen Booten unterschiedliche Namen verwenden kann. Nur der
-- Kapitän eines Boots darf sie festlegen.

alter table public.boat_memberships
  add column nickname text check (nickname is null or char_length(trim(nickname)) between 1 and 40);

create or replace function public.set_boat_member_nickname(
  target_boat_id uuid,
  target_user_id uuid,
  new_nickname text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  normalized_nickname text := nullif(trim(coalesce(new_nickname, '')), '');
begin
  if auth.uid() is null then
    raise exception 'Anmeldung erforderlich';
  end if;

  if not public.is_boat_owner(target_boat_id) then
    raise exception 'Nur der Kapitän kann Nicknames verwalten';
  end if;

  if normalized_nickname is not null and char_length(normalized_nickname) > 40 then
    raise exception 'Ein Nickname darf höchstens 40 Zeichen lang sein';
  end if;

  update public.boat_memberships
  set nickname = normalized_nickname
  where boat_id = target_boat_id and user_id = target_user_id;

  if not found then
    raise exception 'Dieses Crewmitglied gehört nicht zu diesem Boot';
  end if;
end;
$$;

revoke all on function public.set_boat_member_nickname(uuid, uuid, text) from public;
grant execute on function public.set_boat_member_nickname(uuid, uuid, text) to authenticated;
