begin;

do $test$
declare
  admin uuid := gen_random_uuid();
  event_id uuid := gen_random_uuid();
  other_event uuid := gen_random_uuid();
  staff uuid;
  older uuid := gen_random_uuid();
  first_card jsonb;
  export jsonb;
  second jsonb;
  card jsonb;
begin
  insert into auth.users (id, email) values (admin, 'admin-bulk-test@example.invalid');
  insert into drink_pass.operators (user_id, role, label) values (admin, 'admin', 'Test Admin');
  perform set_config('request.jwt.claim.sub', admin::text, true);
  perform public.drink_pass_create_event(event_id, 'Bulk test', current_date, 5);
  perform public.drink_pass_create_event(other_event, 'Other bulk event', current_date, 5);
  perform public.drink_pass_approve('[
    {"fullName":"Bea Staff","identifier":"BULK-STAFF","identifierType":"Staff ID","department":"Ops","role":"staff"},
    {"fullName":"Abe Manager","identifier":"BULK-MANAGER","identifierType":"Staff ID","department":"Ops","role":"manager"}
  ]', event_id);
  perform public.drink_pass_approve('[
    {"fullName":"Elsewhere","identifier":"BULK-OTHER","identifierType":"Staff ID","department":"Ops","role":"staff"}
  ]', other_event);
  select id into strict staff from drink_pass.guests where identifier = 'BULK-STAFF';
  first_card := public.drink_pass_guest_card(event_id, staff);
  -- A guest from before automatic issuance has no card yet.
  insert into drink_pass.guests (id, event_id, full_name, identifier, identifier_type, department, role, allowance, remaining)
    values (older, event_id, 'Cy Older', 'BULK-OLDER', 'Staff ID', 'Ops', 'staff', 5, 5);

  export := public.drink_pass_guest_cards_export(event_id);
  if export->>'eventName' is distinct from 'Bulk test'
     or jsonb_array_length(export->'cards') <> 3
     or jsonb_array_length(export->'skipped') <> 0 then
    raise exception 'Expected all three guests of this event and no others: %', export;
  end if;
  if (select string_agg(c->>'fullName', ',') from jsonb_array_elements(export->'cards') c)
     is distinct from 'Abe Manager,Bea Staff,Cy Older' then
    raise exception 'Cards must be ordered by guest name';
  end if;
  for card in select * from jsonb_array_elements(export->'cards') loop
    if not public.drink_pass_verify_qr('v1.' || (card->>'cardId'), encode(decode(
         translate(split_part(card->>'qr', '.', 3), '-_', '+/') || '=', 'base64'), 'hex'))
       or split_part(card->>'qr', '.', 2) is distinct from card->>'cardId' then
      raise exception 'Every exported QR must be correctly signed: %', card;
    end if;
  end loop;
  if (select c->>'cardType' from jsonb_array_elements(export->'cards') c where c->>'staffId' = 'BULK-MANAGER') <> 'gold'
     or (select c->>'qr' from jsonb_array_elements(export->'cards') c where c->>'staffId' = 'BULK-STAFF')
        is distinct from first_card->>'qr'
     or (select (c->>'issued')::boolean from jsonb_array_elements(export->'cards') c where c->>'staffId' = 'BULK-OLDER')
        is not true
     or (select (c->>'issued')::boolean from jsonb_array_elements(export->'cards') c where c->>'staffId' = 'BULK-STAFF') then
    raise exception 'Export must keep existing cards, issue missing ones and use the right colour';
  end if;

  second := public.drink_pass_guest_cards_export(event_id);
  if (select count(*) from jsonb_array_elements(second->'cards') c where (c->>'issued')::boolean) <> 0
     or second->'cards' is distinct from (select jsonb_agg(c || '{"issued":false}') from jsonb_array_elements(export->'cards') c)
     or (select count(*) from drink_pass.cards c join drink_pass.guests g on g.id = c.guest_id
           where c.status = 'active' and g.identifier in ('BULK-STAFF', 'BULK-MANAGER', 'BULK-OLDER')) <> 3 then
    raise exception 'A second export must reproduce the same QR codes without issuing more cards';
  end if;

  update drink_pass.cards set expires_at = statement_timestamp() - interval '1 minute'
    where guest_id = staff and status = 'active';
  export := public.drink_pass_guest_cards_export(event_id);
  if jsonb_array_length(export->'cards') <> 2
     or export->'skipped'->0->>'staffId' is distinct from 'BULK-STAFF' then
    raise exception 'Expired cards must be reported, not exported: %', export;
  end if;

  begin
    perform public.drink_pass_guest_cards_export(gen_random_uuid());
    raise exception 'An unknown event must be rejected';
  exception when no_data_found then null;
  end;
  update drink_pass.operators set role = 'bartender' where user_id = admin;
  begin
    perform public.drink_pass_guest_cards_export(event_id);
    raise exception 'Bartenders must not export cards';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon', 'public.drink_pass_guest_cards_export(uuid)', 'execute') then
    raise exception 'Anonymous users must not export cards';
  end if;
end;
$test$;

rollback;
