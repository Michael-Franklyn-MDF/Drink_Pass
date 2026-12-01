begin;

do $test$
declare
  admin uuid := gen_random_uuid();
  event_id uuid := gen_random_uuid();
  other_event uuid := gen_random_uuid();
  staff uuid;
  manager uuid;
  existing_guest uuid := gen_random_uuid();
  imported jsonb := '[
    {"fullName":"Test Staff","identifier":"CARD-STAFF","identifierType":"Staff ID","department":"Test","role":"staff"},
    {"fullName":"Test Manager","identifier":"CARD-MANAGER","identifierType":"Staff ID","department":"Test","role":"manager"}
  ]';
  original jsonb;
  replacement jsonb;
  original_id uuid;
  replacement_id uuid;
  device_hash text := repeat('f', 64);
begin
  insert into auth.users (id, email) values (admin, 'admin-card-test@example.invalid');
  insert into drink_pass.operators (user_id, role, label) values (admin, 'admin', 'Test Admin');
  perform set_config('request.jwt.claim.sub', admin::text, true);
  perform public.drink_pass_create_event(event_id, 'Card test', current_date, 5);
  perform public.drink_pass_create_event(other_event, 'Other card event', current_date, 5);
  if public.drink_pass_approve(imported, event_id) is distinct from 2 then
    raise exception 'Expected two imported guests';
  end if;
  select id into strict staff from drink_pass.guests where identifier = 'CARD-STAFF';
  select id into strict manager from drink_pass.guests where identifier = 'CARD-MANAGER';
  original := public.drink_pass_guest_card(event_id, staff);
  original_id := (original->>'cardId')::uuid;
  if original->>'cardType' is distinct from 'blue'
     or public.drink_pass_guest_card(event_id, manager)->>'cardType' is distinct from 'gold'
     or split_part(original->>'qr', '.', 2) is distinct from original_id::text
     or not public.drink_pass_verify_qr('v1.' || original_id::text, encode(decode(
       translate(split_part(original->>'qr', '.', 3), '-_', '+/') || '=', 'base64'
     ), 'hex')) then
    raise exception 'Import must automatically issue correctly signed blue and gold cards';
  end if;
  if public.drink_pass_approve(imported, event_id) is distinct from 0
     or public.drink_pass_guest_card(event_id, staff) is distinct from original then
    raise exception 'Reimport and reprint must preserve the current QR';
  end if;
  begin
    perform public.drink_pass_approve(jsonb_build_array(imported->0 || '{"role":"manager"}'), event_id);
    raise exception 'Duplicate Staff IDs across roles must be rejected';
  exception when unique_violation then null;
  end;
  insert into drink_pass.guests (id, event_id, full_name, identifier, identifier_type, department, role, allowance, remaining)
    values (existing_guest, event_id, 'Existing Guest', 'OLDER', 'Staff ID', 'Test', 'staff', 5, 5);
  if public.drink_pass_guest_card(event_id, existing_guest) is not null
     or public.drink_pass_guest_card(event_id, existing_guest, 'issue')->>'cardId' is null then
    raise exception 'Older guests must be able to generate a card on demand';
  end if;
  insert into drink_pass.devices (event_id, label, bartender_name, bar, key_hash)
    values (event_id, 'Test phone', 'Test bartender', 'Test Bar', device_hash);
  if public.drink_pass_card_redeem(device_hash, original_id, gen_random_uuid())->>'drinksLeft' is distinct from '4' then
    raise exception 'Expected a drink to be recorded before card replacement';
  end if;
  replacement := public.drink_pass_guest_card(event_id, staff, 'replace', original_id);
  replacement_id := (replacement->>'cardId')::uuid;
  if replacement_id is null or replacement_id = original_id
     or public.drink_pass_card_lookup(device_hash, original_id)->>'status' is distinct from 'card_voided'
     or public.drink_pass_card_redeem(device_hash, replacement_id, gen_random_uuid())->>'status' is distinct from 'cooldown_active'
     or (select count(*) from drink_pass.redemptions where guest_id = staff and status = 'accepted') <> 1 then
    raise exception 'Replacing a card must invalidate the old one and preserve redemption history and cooldown';
  end if;
  begin
    perform public.drink_pass_guest_card(event_id, staff, 'replace', original_id);
    raise exception 'A stale replacement request must fail';
  exception when serialization_failure then null;
  end;
  if public.drink_pass_guest_card(event_id, staff) is distinct from replacement then
    raise exception 'A stale request must leave the replacement active';
  end if;
  begin
    perform public.drink_pass_guest_card(other_event, staff);
    raise exception 'A card must belong to the selected event';
  exception when no_data_found then null;
  end;
  update drink_pass.operators set role = 'bartender' where user_id = admin;
  begin
    perform public.drink_pass_guest_card(event_id, staff);
    raise exception 'Bartenders must not have access to Admin card management';
  exception when insufficient_privilege then null;
  end;
  if has_function_privilege('anon', 'public.drink_pass_guest_card(uuid,uuid,text,uuid)', 'execute') then
    raise exception 'Anonymous users must not execute Admin card management';
  end if;
end;
$test$;

rollback;
