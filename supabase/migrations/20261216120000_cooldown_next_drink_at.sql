-- A cooldown refusal says when the guest can be served again, and lookup
-- refuses during the cooldown too, so the bartender knows before Confirm.
-- Deploy this before the matching Edge Functions and bartender app.
begin;

create or replace function drink_pass.card_lookup(p_key_hash text, p_card uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  device drink_pass.devices;
  card drink_pass.cards;
  guest drink_pass.guests;
  latest_served timestamptz;
  drinks_left integer;
begin
  select * into device from drink_pass.devices where key_hash = p_key_hash and active;
  if not found then return jsonb_build_object('status', 'unknown_device'); end if;
  if p_card is null then return jsonb_build_object('status', 'invalid_signature'); end if;

  select * into card from drink_pass.cards where id = p_card and event_id = device.event_id;
  if not found then return jsonb_build_object('status', 'card_not_found'); end if;
  if card.status <> 'active' then return jsonb_build_object('status', 'card_voided'); end if;
  if card.expires_at <= statement_timestamp() then return jsonb_build_object('status', 'card_expired'); end if;

  select * into strict guest from drink_pass.guests where id = card.guest_id;

  -- Same five-minute rule as card_redeem, so the bartender hears it before Confirm.
  select max(r.server_timestamp) into latest_served from drink_pass.redemptions r
    where r.event_id = card.event_id and r.guest_id = guest.id and r.status = 'accepted';
  if latest_served > statement_timestamp() - interval '5 minutes' then
    return jsonb_build_object('status', 'cooldown_active',
      'nextDrinkAt', latest_served + interval '5 minutes');
  end if;

  if guest.role = 'staff' then
    select guest.allowance - count(*) into drinks_left from drink_pass.redemptions r
      where r.event_id = card.event_id and r.guest_id = guest.id and r.status = 'accepted';
    drinks_left := greatest(0, drinks_left);
  end if;

  return jsonb_build_object('status', 'eligible', 'name', guest.full_name,
    'department', guest.department, 'cardType', card.card_type, 'role', guest.role,
    'staffId', case when guest.identifier_type = 'Staff ID' then guest.identifier end,
    'drinksLeft', drinks_left);
end;
$$;

create or replace function drink_pass.card_redeem(p_key_hash text, p_card uuid, p_request uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  device drink_pass.devices;
  card drink_pass.cards;
  guest drink_pass.guests;
  prior drink_pass.redemptions;
  latest drink_pass.redemptions;
  latest_seen uuid;
  drinks_left integer;
  decided_at timestamptz;
  outcome text;
  result jsonb;
begin
  if p_request is null then return jsonb_build_object('status', 'invalid_request'); end if;
  select * into device from drink_pass.devices where key_hash = p_key_hash and active for share;
  if not found then return jsonb_build_object('status', 'unknown_device'); end if;

  -- The same device can retry a confirmation while its first request is still in flight.
  perform pg_advisory_xact_lock(hashtextextended(device.id::text || p_request::text, 0));
  select * into prior from drink_pass.redemptions r
    where r.device_id = device.id and r.request_id = p_request;
  if found then
    if prior.requested_card_id is distinct from p_card then
      return jsonb_build_object('status', 'request_conflict');
    end if;
    return prior.response - 'drink';
  end if;

  if p_card is null then
    outcome := 'invalid_signature';
  else
    select * into card from drink_pass.cards where id = p_card and event_id = device.event_id;
    if not found then
      outcome := 'card_not_found';
    else
      select r.id into latest_seen from drink_pass.redemptions r
        where r.event_id = card.event_id and r.guest_id = card.guest_id and r.status = 'accepted'
        order by r.server_timestamp desc, r.id desc limit 1;

      -- Always lock guest before card. Card reissue must follow the same order.
      select * into strict guest from drink_pass.guests where id = card.guest_id for update;
      select * into strict card from drink_pass.cards where id = p_card for share;
      decided_at := clock_timestamp();
      if card.status <> 'active' then
        outcome := 'card_voided';
      elsif card.expires_at <= decided_at then
        outcome := 'card_expired';
      else
        select * into latest from drink_pass.redemptions r
          where r.event_id = card.event_id and r.guest_id = guest.id and r.status = 'accepted'
          order by r.server_timestamp desc, r.id desc limit 1;
        if guest.role = 'staff' then
          select guest.allowance - count(*) into drinks_left from drink_pass.redemptions r
            where r.event_id = card.event_id and r.guest_id = guest.id and r.status = 'accepted';
        end if;

        if latest.server_timestamp > decided_at - interval '5 minutes' then
          outcome := case when latest.id is distinct from latest_seen then 'already_redeemed' else 'cooldown_active' end;
          if outcome = 'cooldown_active' then
            result := jsonb_build_object('status', outcome,
              'nextDrinkAt', latest.server_timestamp + interval '5 minutes');
          end if;
        elsif drinks_left <= 0 then
          outcome := 'no_drinks_left';

        else
          outcome := 'accepted';
          result := jsonb_build_object('status', outcome, 'name', guest.full_name,
            'staffId', case when guest.identifier_type = 'Staff ID' then guest.identifier end,
            'role', guest.role, 'bartender', device.bartender_name,
            'servedAt', decided_at, 'drinksLeft', drinks_left - 1);
        end if;
      end if;
    end if;
  end if;

  result := coalesce(result, jsonb_build_object('status', outcome));
  insert into drink_pass.redemptions (
    event_id, guest_id, card_id, device_id, bar, request_id, requested_card_id,
    server_timestamp, status, response
  ) values (
    device.event_id, card.guest_id, card.id, device.id, device.bar, p_request,
    p_card,
    coalesce(decided_at, clock_timestamp()), outcome, result
  );
  return result;
end;
$$;

commit;
