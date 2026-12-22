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
