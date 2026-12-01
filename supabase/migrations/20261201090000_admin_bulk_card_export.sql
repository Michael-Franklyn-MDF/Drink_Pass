begin;

-- Admin bulk export of every guest's signed card QR for printing.
-- Issues a card for guests who have none; never changes an existing card.
create function public.drink_pass_guest_cards_export(p_event uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  guest record;
  card drink_pass.cards;
  expected_type text;
  issued boolean;
  signed text;
  exported jsonb[] := '{}';
  skipped jsonb[] := '{}';
  event_name text;
begin
  if not exists (select 1 from drink_pass.operators where user_id = auth.uid() and role = 'admin') then
    raise exception using message = 'Admin access required.', errcode = '42501';
  end if;
  -- Match provisioning, import and guest-card lock order: event, then guest, then card.
  perform 1 from drink_pass.card_events where event_id = p_event for no key update;
  if not found then
    raise exception using message = 'Select a physical-card event.', errcode = 'P0002';
  end if;
  select name into strict event_name from drink_pass.events where id = p_event;
  -- Fail before issuing anything if this environment cannot sign.
  perform drink_pass.qr_signature('v1.' || p_event::text);

  for guest in
    select g.*, count(*) over (partition by lower(g.identifier)) as id_matches
    from drink_pass.guests g where g.event_id = p_event
    order by lower(g.full_name), g.id
  loop
    if guest.identifier_type <> 'Staff ID' or btrim(guest.identifier) = '' or guest.id_matches <> 1 then
      skipped := skipped || jsonb_build_object('staffId', guest.identifier, 'fullName', guest.full_name,
        'reason', 'Needs a unique Staff ID.');
      continue;
    end if;

    expected_type := case when guest.role = 'manager' then 'gold' else 'blue' end;
    issued := false;
    select * into card from drink_pass.cards c
      where c.event_id = p_event and c.guest_id = guest.id and c.status = 'active';
    if card.id is null then
      perform 1 from drink_pass.guests g where g.id = guest.id for update;
      insert into drink_pass.cards (event_id, guest_id, card_type) values (p_event, guest.id, expected_type)
        returning * into card;
      issued := true;
    end if;

    if card.card_type <> expected_type then
      skipped := skipped || jsonb_build_object('staffId', guest.identifier, 'fullName', guest.full_name,
        'reason', 'Has the wrong card colour. Regenerate it in Manage QR.');
    elsif card.expires_at <= statement_timestamp() then
      skipped := skipped || jsonb_build_object('staffId', guest.identifier, 'fullName', guest.full_name,
        'reason', 'QR has expired. Regenerate it in Manage QR.');
    else
      signed := 'v1.' || card.id::text;
      exported := exported || jsonb_build_object(
        'staffId', guest.identifier, 'fullName', guest.full_name, 'department', guest.department,
        'role', guest.role, 'cardType', card.card_type, 'cardId', card.id, 'issued', issued,
        'qr', signed || '.' || translate(rtrim(encode(drink_pass.qr_signature(signed), 'base64'), '='), '+/', '-_'));
    end if;
  end loop;

  return jsonb_build_object('eventName', event_name,
    'cards', to_jsonb(exported), 'skipped', to_jsonb(skipped));
end;
$$;

revoke all on function public.drink_pass_guest_cards_export(uuid) from public, anon, authenticated;
grant execute on function public.drink_pass_guest_cards_export(uuid) to authenticated;

commit;
