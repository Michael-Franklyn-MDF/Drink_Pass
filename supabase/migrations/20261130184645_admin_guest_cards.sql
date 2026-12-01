begin;

create or replace function public.drink_pass_approve(p_profiles jsonb, p_event uuid default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  scope_id uuid := drink_pass.event_id(p_event);
  added integer;
  default_balance integer;
  uses_cards boolean;
begin
  if not exists (select 1 from drink_pass.operators where user_id = auth.uid() and role = 'admin') then
    raise exception using message = 'Admin access required.', errcode = '42501';
  end if;
  select default_vouchers into default_balance from drink_pass.events where id = scope_id;
  if not found then raise exception 'This event link is no longer valid.'; end if;

  perform 1 from drink_pass.card_events where event_id = scope_id for no key update;
  uses_cards := found;
  if uses_cards and exists (
    with incoming as (
      select lower(btrim(p->>'identifier')) as staff_id, p->>'role' as role
      from jsonb_array_elements(p_profiles) p
    ), identities as (
      select staff_id, role from incoming
      union
      select lower(g.identifier), g.role from drink_pass.guests g
      where g.event_id = scope_id and lower(g.identifier) in (select staff_id from incoming)
    )
    select 1 from identities group by staff_id having count(*) > 1
  ) then
    raise exception using message = 'Each guest needs a unique Staff ID within this event.', errcode = '23505';
  end if;

  with inserted as (
    insert into drink_pass.guests (event_id, full_name, identifier, identifier_type, department, role, allowance, remaining)
      select scope_id, btrim(p->>'fullName'), btrim(p->>'identifier'), p->>'identifierType', btrim(p->>'department'),
        p->>'role', balance, balance
      from jsonb_array_elements(p_profiles) p
      cross join lateral (select case when p->>'role' = 'staff' then coalesce((p->>'remaining')::integer, default_balance) end as balance) v
      on conflict (event_id, role, identifier_type, lower(identifier)) do nothing
      returning id, role
  ), issued as (
    insert into drink_pass.cards (event_id, guest_id, card_type)
      select scope_id, id, case when role = 'manager' then 'gold' else 'blue' end
      from inserted where uses_cards
  )
  select count(*) into added from inserted;

  if uses_cards and added > 0 then
    -- Roll back the import if this event cannot produce a scannable signature.
    perform drink_pass.qr_signature('v1.' || scope_id::text);
  end if;
  return added;
end;
$$;

create function public.drink_pass_guest_card(
  p_event uuid, p_guest uuid, p_action text default 'view', p_expected_card uuid default null
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  guest drink_pass.guests;
  card drink_pass.cards;
  expected_type text;
  signed text;
begin
  if not exists (select 1 from drink_pass.operators where user_id = auth.uid() and role = 'admin') then
    raise exception using message = 'Admin access required.', errcode = '42501';
  end if;
  if p_action is null or p_action not in ('view', 'issue', 'replace') then
    raise exception using message = 'Choose a valid card action.', errcode = '22023';
  end if;
  if p_action = 'view' then
    perform 1 from drink_pass.card_events where event_id = p_event;
  else
    -- Match provisioning and redemption lock order when changing the active card.
    perform 1 from drink_pass.card_events where event_id = p_event for no key update;
  end if;
  if not found then
    raise exception using message = 'Select a physical-card event.', errcode = 'P0002';
  end if;

  if p_action = 'view' then
    select * into guest from drink_pass.guests where id = p_guest and event_id = p_event;
  else
    select * into guest from drink_pass.guests where id = p_guest and event_id = p_event for update;
  end if;
  if not found then
    raise exception using message = 'This guest is not in the selected event.', errcode = 'P0002';
  end if;
  if guest.identifier_type <> 'Staff ID' or btrim(guest.identifier) = '' or exists (
    select 1 from drink_pass.guests g
    where g.event_id = p_event and lower(g.identifier) = lower(guest.identifier) and g.id <> guest.id
  ) then
    raise exception using message = 'This guest needs a unique Staff ID within this event.', errcode = '23505';
  end if;
  expected_type := case when guest.role = 'manager' then 'gold' else 'blue' end;
  select * into card from drink_pass.cards where event_id = p_event and guest_id = p_guest and status = 'active';

  if p_action = 'replace' then
    if p_expected_card is null or card.id is distinct from p_expected_card then
      raise exception using message = 'This QR changed. Reopen the guest card to view the current QR.', errcode = '40001';
    end if;
    update drink_pass.cards set status = 'replaced', voided_at = clock_timestamp() where id = card.id;
    card := null;
  end if;
  if card.id is null then
    if p_action = 'view' then return null; end if;
    insert into drink_pass.cards (event_id, guest_id, card_type) values (p_event, p_guest, expected_type)
      returning * into card;
  elsif card.card_type <> expected_type and p_action = 'issue' then
    raise exception using message = 'This QR has the wrong card type. Regenerate it to match the guest.', errcode = '22023';
  end if;

  signed := 'v1.' || card.id::text;
  return jsonb_build_object(
    'cardId', card.id,
    'cardType', card.card_type,
    'expired', coalesce(card.expires_at <= statement_timestamp(), false),
    'qr', signed || '.' || translate(rtrim(encode(drink_pass.qr_signature(signed), 'base64'), '='), '+/', '-_')
  );
end;
$$;

revoke all on function public.drink_pass_guest_card(uuid, uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.drink_pass_guest_card(uuid, uuid, text, uuid) to authenticated;

commit;
