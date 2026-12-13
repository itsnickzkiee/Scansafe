-- Applied production migration: lock_chat_until_confirmed_accommodation.
-- Historical release evidence. Do not rerun against the deployed database.
BEGIN;
SET LOCAL lock_timeout='2s';
SET LOCAL statement_timeout='20s';
CREATE FUNCTION scansafe_private.chat_assignment_allowed(p_user uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path = '' AS $f$
 SELECT coalesce((
  SELECT e.approval_status='approved' AND EXISTS (
    SELECT 1 FROM scansafe_private.active_reservation_ledger l
    JOIN public.accommodation_spaces s ON s.space_id=l.space_id
    WHERE l.group_id=e.group_id AND l.reserved_slots>0 AND s.status<>'inactive'
  )
  FROM public.evacuees e JOIN public.profiles p ON p.id=e.auth_user_id AND p.role='evacuee'
  WHERE e.auth_user_id=p_user ORDER BY e.evacuee_id DESC LIMIT 1
 ),false);
$f$;
REVOKE ALL ON FUNCTION scansafe_private.chat_assignment_allowed(uuid) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
CREATE FUNCTION scansafe_private.chat_assignment_status(p_user uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $f$
DECLARE uid uuid:=auth.uid(); allowed boolean;
BEGIN
 IF uid IS NULL OR p_user IS NULL OR NOT coalesce(
  (uid=p_user AND public.current_user_role()='evacuee') OR coalesce(public.is_staff(),false),false
 ) THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Chat status is not authorized'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=p_user AND p.role='evacuee') THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Evacuee account required'; END IF;
 allowed:=scansafe_private.chat_assignment_allowed(p_user);
 RETURN jsonb_build_object('viewer_id',uid,'evacuee_user_id',p_user,'enabled',allowed,'reason',CASE WHEN allowed THEN NULL ELSE 'Chat unlocks after confirmed accommodation assignment.' END);
END;
$f$;
REVOKE ALL ON FUNCTION scansafe_private.chat_assignment_status(uuid) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION scansafe_private.chat_assignment_status(uuid) TO authenticated;
CREATE FUNCTION public.get_scansafe_chat_assignment_status(p_user uuid)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path='' AS $f$
 SELECT scansafe_private.chat_assignment_status(p_user);
$f$;
REVOKE ALL ON FUNCTION public.get_scansafe_chat_assignment_status(uuid) FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
GRANT EXECUTE ON FUNCTION public.get_scansafe_chat_assignment_status(uuid) TO authenticated;
CREATE FUNCTION scansafe_private.guard_chat_assignment()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $f$
BEGIN
 IF EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=NEW.sender_id AND p.role='evacuee')
    AND NOT scansafe_private.chat_assignment_allowed(NEW.sender_id)
 THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Chat unlocks after confirmed accommodation assignment.'; END IF;
 IF EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=NEW.receiver_id AND p.role='evacuee')
    AND NOT scansafe_private.chat_assignment_allowed(NEW.receiver_id)
 THEN RAISE EXCEPTION USING ERRCODE='42501',MESSAGE='Chat unlocks after confirmed accommodation assignment.'; END IF;
 RETURN NEW;
END;
$f$;
REVOKE ALL ON FUNCTION scansafe_private.guard_chat_assignment() FROM PUBLIC,anon,authenticated,scansafe_ilp_service;
CREATE TRIGGER aa_scansafe_guard_chat_assignment BEFORE INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION scansafe_private.guard_chat_assignment();
DO $verify$ BEGIN
 IF scansafe_private.chat_assignment_allowed(NULL::uuid) THEN RAISE EXCEPTION 'Missing user unexpectedly eligible'; END IF;
 IF has_function_privilege('anon','public.get_scansafe_chat_assignment_status(uuid)','EXECUTE') OR NOT has_function_privilege('authenticated','public.get_scansafe_chat_assignment_status(uuid)','EXECUTE') OR has_function_privilege('authenticated','scansafe_private.guard_chat_assignment()','EXECUTE') OR has_function_privilege('authenticated','scansafe_private.chat_assignment_allowed(uuid)','EXECUTE') THEN RAISE EXCEPTION 'Unexpected permissions'; END IF;
END $verify$;
COMMIT;