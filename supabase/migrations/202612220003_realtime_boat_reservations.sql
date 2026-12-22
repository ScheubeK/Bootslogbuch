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
