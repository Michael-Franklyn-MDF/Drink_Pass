create function pg_temp.provision(p jsonb)
returns jsonb language plpgsql set search_path = '' as $$
declare
  event uuid := (p->>'event')::uuid;
  action text := p->>'action';
  applying boolean := (p->>'apply')::boolean;
  staff_id text := p->>'staffId';
  replacing uuid := (p->>'replace')::uuid;
  device_id uuid := (p->>'id')::uuid;
  guest record;
  card drink_pass.cards;
  device drink_pass.devices;
  card_id uuid;
  card_type text;
  signed text;
  cards jsonb := '[]';
  state text;
begin
  if not exists (select 1 from drink_pass.card_events e where e.event_id = event) then
    raise exception 'Drink Pass: Select an existing physical-card event.';
  end if;
  if applying then
    -- Serialize operator commands for this event. Guest locks below also serialize card changes with redemption.
    perform 1 from drink_pass.card_events e where e.event_id = event for no key update;
  end if;

  if action = 'cards' then
    perform drink_pass.qr_signature('v1.' || event::text);

    for guest in select g.*, count(*) over (partition by lower(g.identifier)) as id_matches
      from drink_pass.guests g where g.event_id = event
        and (staff_id is null or lower(g.identifier) = lower(staff_id)) order by g.id
    loop
      if guest.id_matches <> 1 or guest.identifier_type <> 'Staff ID' or btrim(guest.identifier) = '' then
        raise exception 'Drink Pass: Each selected guest must have a unique Staff ID within this event.';
      end if;
      if applying then
        perform 1 from drink_pass.guests g where g.id = guest.id for update;
      end if;
      select * into card from drink_pass.cards c
        where c.event_id = event and c.guest_id = guest.id and c.status = 'active';
      if replacing is not null and card.id is distinct from replacing then
        raise exception 'Drink Pass: The card to replace is no longer active for this guest.';
      end if;
      card_type := case when guest.role = 'manager' then 'gold' else 'blue' end;
      if replacing is null and card.id is not null and card.card_type <> card_type then
        raise exception 'Drink Pass: An active card has the wrong guest type. Replace it explicitly.';
      end if;
      state := case when replacing is not null then 'replace' when card.id is null then 'issue' else 'reuse' end;
      card_id := card.id;
      if applying and state <> 'reuse' then
        if state = 'replace' then
          update drink_pass.cards set status = 'replaced', voided_at = clock_timestamp() where id = replacing;
        end if;
        insert into drink_pass.cards (event_id, guest_id, card_type)
          values (event, guest.id, card_type) returning id into card_id;
      end if;
      signed := 'v1.' || card_id::text;
      cards := cards || jsonb_build_array(jsonb_strip_nulls(jsonb_build_object(
        'staffId', guest.identifier, 'cardType', card_type, 'action', state, 'cardId', card_id,
        'qr', case when applying then signed || '.' || translate(
          rtrim(encode(drink_pass.qr_signature(signed), 'base64'), '='), '+/', '-_') end
      )));
    end loop;
    if cards = '[]'::jsonb then raise exception 'Drink Pass: No matching guest in this event.'; end if;
    return jsonb_build_object('eventId', event, 'cards', cards);
  end if;

  if action = 'revoke-device' then
    select * into device from drink_pass.devices d where d.event_id = event and d.id = device_id;
    if not found then raise exception 'Drink Pass: Device ID was not found in this event.'; end if;
    if applying then update drink_pass.devices set active = false where id = device_id; end if;
    return jsonb_build_object('eventId', event, 'deviceId', device_id,
      'action', case when device.active then 'revoke' else 'already revoked' end);
  end if;

  select * into device from drink_pass.devices d where d.id = device_id;
  if found then
    if device.event_id <> event or not device.active or device.label <> p->>'label'
      or device.bartender_name <> p->>'bartender' or device.bar <> p->>'bar' or device.key_hash <> p->>'hash' then
      raise exception 'Drink Pass: This credential file does not match an active device with those details.';
    end if;
    return jsonb_build_object('eventId', event, 'deviceId', device_id, 'action', 'reuse');
  end if;

  if replacing is not null then
    perform 1 from drink_pass.devices d where d.event_id = event and d.id = replacing and d.active;
    if not found then raise exception 'Drink Pass: Device to replace is not active in this event.'; end if;
  end if;
  if exists (select 1 from drink_pass.devices d where d.event_id = event and d.active
    and lower(d.label) = lower(p->>'label') and d.id is distinct from replacing) then
    raise exception 'Drink Pass: An active device already uses this label. Reuse its credential file or explicitly replace it.';
  end if;
  if applying then
    if replacing is not null then update drink_pass.devices set active = false where id = replacing; end if;
    insert into drink_pass.devices (id, event_id, label, bartender_name, bar, key_hash)
      values (device_id, event, p->>'label', p->>'bartender', p->>'bar', p->>'hash');
  end if;
  return jsonb_build_object('eventId', event, 'deviceId', device_id,
    'action', case when replacing is null then 'register' else 'replace' end);
end;
$$;
