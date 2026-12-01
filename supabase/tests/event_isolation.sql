begin;

do $test$
declare
  admin_id uuid := gen_random_uuid();
  bartender_id uuid := gen_random_uuid();
  first_event uuid := gen_random_uuid();
  second_event uuid := gen_random_uuid();
  legacy_event uuid := gen_random_uuid();
  retained_event uuid := gen_random_uuid();
  legacy_session uuid := gen_random_uuid();
  retained_session uuid := gen_random_uuid();
  legacy_drink uuid;
  retained_drink uuid;
  legacy_voucher uuid;
  retained_voucher uuid;
  legacy_history jsonb;
  legacy_invite uuid;
  retained_invite uuid;
  registration jsonb := '{"fullName":"Unclaimed Guest","identifier":"UNCLAIMED","identifierType":"Staff ID","department":"Test","role":"staff"}';
  first_guest uuid;
  card_id uuid;
  device_hash text := repeat('e', 64);
  manager_card uuid;
  rehearsal jsonb;
  state jsonb;
  profiles jsonb := '[
    {"fullName":"Staff Guest","identifier":"E-STF","identifierType":"Staff ID","department":"Test","role":"staff"},
    {"fullName":"Manager Guest","identifier":"E-MGR","identifierType":"Staff ID","department":"Test","role":"manager"}
  ]';
begin
  insert into auth.users (id, email)
    values (admin_id, admin_id || '@example.invalid'), (bartender_id, bartender_id || '@example.invalid');
  insert into drink_pass.operators (user_id, role, label)
    values (admin_id, 'admin', 'Test admin'), (bartender_id, 'bartender', 'Rehearsal bartender');

  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  rehearsal := public.drink_pass_state('admin');
  if rehearsal->'event'->>'isDefault' is distinct from 'true' then
    raise exception 'Old operator links must still resolve to the rehearsal';
  end if;

  if has_function_privilege('authenticated', 'drink_pass.retire_digital_vouchers(uuid)', 'execute')
    or has_function_privilege('anon', 'drink_pass.retire_digital_vouchers(uuid)', 'execute')
    or has_function_privilege('anon', 'drink_pass.drink_pass_voucher(uuid,text,uuid,uuid)', 'execute')
    or has_function_privilege('authenticated', 'drink_pass.drink_pass_redeem(uuid,uuid)', 'execute') then
    raise exception 'Clients must use the event-checked endpoints';
  end if;

  insert into drink_pass.events (id, name, event_date, default_vouchers)
    values (legacy_event, 'Legacy A', current_date, 5), (retained_event, 'Legacy B', current_date, 5);
  insert into drink_pass.guests (event_id, full_name, identifier, identifier_type, department, role, allowance, remaining, session_hash)
    values (legacy_event, 'Legacy A', 'LEG-A', 'Staff ID', 'Test', 'staff', 5, 5, drink_pass.session_hash(legacy_session)),
           (retained_event, 'Legacy B', 'LEG-B', 'Staff ID', 'Test', 'staff', 5, 5, drink_pass.session_hash(retained_session));
  insert into drink_pass.guests (event_id, full_name, identifier, identifier_type, department, role, allowance, remaining)
    values (legacy_event, 'Unclaimed Guest', 'UNCLAIMED', 'Staff ID', 'Test', 'staff', 5, 5),
           (retained_event, 'Unclaimed Guest', 'UNCLAIMED', 'Staff ID', 'Test', 'staff', 5, 5);
  select invite into strict legacy_invite from drink_pass.guests where event_id = legacy_event and identifier = 'UNCLAIMED';
  select invite into strict retained_invite from drink_pass.guests where event_id = retained_event and identifier = 'UNCLAIMED';
  legacy_drink := gen_random_uuid();
  retained_drink := gen_random_uuid();
  insert into drink_pass.drinks (event_id, id, name, stock)
    values (legacy_event, legacy_drink, 'Legacy drink', 5), (retained_event, retained_drink, 'Retained drink', 5);
  legacy_voucher := (public.drink_pass_voucher(legacy_session, 'open', legacy_drink, legacy_event)->>'id')::uuid;
  perform set_config('request.jwt.claim.sub', bartender_id::text, true);
  if public.drink_pass_redeem(legacy_voucher, legacy_event)->>'status' is distinct from 'accepted' then
    raise exception 'Legacy redemption must still work before cutover';
  end if;
  perform set_config('request.jwt.claim.sub', admin_id::text, true);
  legacy_history := public.drink_pass_state('admin', p_event => legacy_event)->'orders';
  legacy_voucher := (public.drink_pass_voucher(legacy_session, 'open', legacy_drink, legacy_event)->>'id')::uuid;
  retained_voucher := (public.drink_pass_voucher(retained_session, 'open', retained_drink, retained_event)->>'id')::uuid;

  if public.drink_pass_create_event(first_event, 'Cards A', current_date, 5)->>'usesCards' is distinct from 'true' then
    raise exception 'New events must use physical cards';
  end if;
  perform public.drink_pass_create_event(first_event, 'Cards A', current_date, 5);
  perform public.drink_pass_create_event(second_event, 'Cards B', current_date, 5);
  if legacy_voucher is null or retained_voucher is null
    or (select count(*) from drink_pass.vouchers where id in (legacy_voucher, retained_voucher) and status = 'open') <> 2 then
    raise exception 'Creating card events must preserve open vouchers';
  end if;
  begin
    perform drink_pass.retire_digital_vouchers(null);
    raise exception using message = 'Retirement must require an explicit event.', errcode = '23514';
  exception when raise_exception then null;
  end;
  if drink_pass.retire_digital_vouchers(legacy_event) <> 1
    or drink_pass.retire_digital_vouchers(legacy_event) <> 0 then
    raise exception 'Retirement must cancel only outstanding vouchers and be retryable';
  end if;
  if (select status from drink_pass.vouchers where id = legacy_voucher) is distinct from 'cancelled'
    or (select status from drink_pass.vouchers where id = retained_voucher) is distinct from 'open'
    or public.drink_pass_voucher(legacy_session, 'open', legacy_drink, legacy_event) is not null
    or public.drink_pass_state('admin', p_event => legacy_event)->'orders' is distinct from legacy_history
    or public.drink_pass_register(registration, legacy_invite, gen_random_uuid(), legacy_event)
    or not public.drink_pass_register(registration, retained_invite, gen_random_uuid(), retained_event)
    or public.drink_pass_voucher(retained_session, 'open', retained_drink, retained_event)->>'id'
      is distinct from retained_voucher::text then
    raise exception 'Retirement must preserve history and leave the other event usable';
  end if;
  if jsonb_array_length(public.drink_pass_state('staff', retained_session, retained_event)->'guests') <> 1 then
    raise exception 'The active legacy guest must retain access';
  end if;
  begin
    perform public.drink_pass_state('staff', legacy_session, legacy_event);
    raise exception 'Retired events must reject guest sessions';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.drink_pass_state('manager', retained_session, first_event);
    raise exception 'Card events must reject guest sessions';
  exception when insufficient_privilege then null;
  end;
  state := public.drink_pass_state('admin', p_event => first_event);
  if state->'orders' <> '[]'::jsonb or state->'guests' <> '[]'::jsonb or state->'drinks' <> '[]'::jsonb
    or (select count(*) from jsonb_array_elements(state->'events') e where e->>'id' = first_event::text) <> 1 then
    raise exception 'New events must be empty and creation must be idempotent';
  end if;

  if public.drink_pass_approve(profiles, first_event) <> 2
     or public.drink_pass_approve(profiles, second_event) <> 2
     or public.drink_pass_approve(profiles, first_event) <> 0 then
    raise exception 'Admin must manage staff and manager guests independently per event';
  end if;

  if to_regprocedure('public.drink_pass_card_menu(text,jsonb,uuid)') is not null then
    raise exception 'Card events must not offer a drink menu';
  end if;
  begin
    perform public.drink_pass_approve(
      jsonb_build_array((profiles->0) || '{"identifier":"0712345678","identifierType":"Phone number"}'),
      first_event
    );
    raise exception using message = 'Card events accepted a phone number as a staff ID.', errcode = '23514';
  exception when raise_exception then null;
  end;

  state := public.drink_pass_state('admin', p_event => first_event);
  if state->'drinks' <> '[]'::jsonb
    or exists (select 1 from jsonb_array_elements(state->'guests') g where g ? 'invite')
    or state->'guests'->0->>'remaining' is not null or state->'guests'->1->>'remaining' is distinct from '5' then
    raise exception 'Card event Admin state must show only guest balances';
  end if;

  first_guest := (state->'guests'->1->>'id')::uuid;
  select id into strict card_id from drink_pass.cards
    where event_id = first_event and guest_id = first_guest and card_type = 'blue' and status = 'active';
  select id into strict manager_card from drink_pass.cards
    where event_id = first_event and guest_id = (state->'guests'->0->>'id')::uuid
      and card_type = 'gold' and status = 'active';
  insert into drink_pass.devices (event_id, label, bartender_name, bar, key_hash)
    values (first_event, 'Phone A', 'Amina', 'Bar 1', device_hash);
  if public.drink_pass_card_redeem(device_hash, card_id, gen_random_uuid())->>'status' is distinct from 'accepted'
    or public.drink_pass_card_redeem(device_hash, manager_card, gen_random_uuid())->>'status' is distinct from 'accepted' then
    raise exception 'Card redemption must work without a configured drink';
  end if;

  update drink_pass.devices set bartender_name = 'Second shift' where key_hash = device_hash;
  state := public.drink_pass_state('admin', p_event => first_event);
  if jsonb_array_length(state->'orders') <> 2
    or not exists (select 1 from jsonb_array_elements(state->'orders') o
      where o->'guest'->>'fullName' = 'Staff Guest' and o->'guest'->>'staffId' = 'E-STF'
        and o->'guest'->>'role' = 'staff' and o->>'bartender' = 'Amina' and not o ? 'drink')
    or not exists (select 1 from jsonb_array_elements(state->'orders') o
      where o->'guest'->>'staffId' = 'E-MGR' and o->'guest'->>'role' = 'manager')
    or state->'guests'->1->>'remaining' is distinct from '4' then
    raise exception 'Admin must see both guest types and the original bartender attribution';
  end if;
  state := public.drink_pass_state('admin', p_event => second_event);
  if state->'orders' <> '[]'::jsonb or state->'drinks' <> '[]'::jsonb
    or state->'guests'->1->>'remaining' is distinct from '5' then
    raise exception 'Card activity changed another event';
  end if;
  if public.drink_pass_state('admin')->'orders' is distinct from rehearsal->'orders' then
    raise exception 'Rehearsal order history must survive';
  end if;

  perform set_config('request.jwt.claim.sub', bartender_id::text, true);
  perform public.drink_pass_state('bartender');
  if public.drink_pass_redeem(legacy_voucher, legacy_event)->>'status' is distinct from 'invalid'
    or public.drink_pass_redeem(retained_voucher, retained_event)->>'status' is distinct from 'accepted' then
    raise exception 'Bartenders must be able to redeem only from the active legacy event';
  end if;
  begin
    perform public.drink_pass_state('bartender', p_event => first_event);
    raise exception 'Web bartender must use Flutter for card events';
  exception when insufficient_privilege then null;
  end;
end;
$test$;

rollback;
