CREATE VIEW scansafe_private.active_reservation_ledger WITH (security_invoker=true) AS  SELECT 'whole'::text AS reservation_mode,
    assignment_id AS reservation_id,
    group_id,
    operation_id,
    space_id,
    occupant_count::bigint AS reserved_slots
   FROM accommodation_assignments a
  WHERE assignment_status = 'active'::text;
