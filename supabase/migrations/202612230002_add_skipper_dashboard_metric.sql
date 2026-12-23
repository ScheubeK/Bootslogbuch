-- Die neue Skipper-Kachel wird für Personen ergänzt, die bisher die
-- unveränderte Standardauswahl verwenden. Individuelle Dashboard-Auswahlen
-- bleiben unverändert und können die Kachel in den Settings aktivieren.

alter table public.profiles
  alter column dashboard_metrics set default '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal", "skipperTrips"]'::jsonb;

update public.profiles
set dashboard_metrics = '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal", "skipperTrips"]'::jsonb
where dashboard_metrics = '["trips", "engine", "seaTime", "wine", "costPerEngine", "costPerTrip", "costTotal"]'::jsonb;
