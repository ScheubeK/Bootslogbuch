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
