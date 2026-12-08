ALTER TABLE scansafe_private.shelter_incidents ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.shelter_incident_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.relief_stock ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.relief_stock_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.registration_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.announcement_publications ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.announcement_recipients ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.verified_household_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.roster_reconciliation_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.member_arrivals ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.personnel_access_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.support_message_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.support_duty ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.member_departures ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.operational_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.personnel_duties ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.member_visits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.shelters ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.evacuee_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accommodation_spaces ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.evacuee_needs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scan_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.barcodes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.evacuees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.accommodation_plan_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.report_exports ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.household_split_proposals ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.sms_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.sms_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.accommodation_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.manual_allocation_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.need_priority_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_barcode_aliases ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.household_contact_updates ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.household_correction_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.need_request_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.need_request_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_operation_stays ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_conversation_archives ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_conversation_clears ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.need_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_registration_review_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.need_staff_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.need_item_fulfillments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_account_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.scansafe_stay_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.household_roster_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE scansafe_private.household_roster_members ENABLE ROW LEVEL SECURITY;
CREATE POLICY "profiles read own or staff" ON public.profiles AS PERMISSIVE FOR SELECT TO authenticated USING (((id = auth.uid()) OR is_staff()));
CREATE POLICY "profiles staff manage" ON public.profiles AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "authenticated read shelters" ON public.shelters AS PERMISSIVE FOR SELECT TO authenticated USING (true);
CREATE POLICY "staff manage shelters" ON public.shelters AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "authenticated read spaces" ON public.accommodation_spaces AS PERMISSIVE FOR SELECT TO authenticated USING (true);
CREATE POLICY "staff manage spaces" ON public.accommodation_spaces AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "staff manage evacuee groups" ON public.evacuee_groups AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "evacuee read own or staff read all" ON public.evacuees AS PERMISSIVE FOR SELECT TO authenticated USING (((auth_user_id = auth.uid()) OR is_staff()));
CREATE POLICY "staff insert evacuees" ON public.evacuees AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (is_staff());
CREATE POLICY "staff update evacuees" ON public.evacuees AS PERMISSIVE FOR UPDATE TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "staff delete evacuees" ON public.evacuees AS PERMISSIVE FOR DELETE TO authenticated USING (is_staff());
CREATE POLICY "staff manage needs" ON public.evacuee_needs AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "evacuee read own needs" ON public.evacuee_needs AS PERMISSIVE FOR SELECT TO authenticated USING (((EXISTS ( SELECT 1
   FROM evacuees e
  WHERE ((e.evacuee_id = evacuee_needs.evacuee_id) AND (e.auth_user_id = auth.uid())))) OR is_staff()));
CREATE POLICY "staff manage assignments" ON public.accommodation_assignments AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "evacuee read own group assignment" ON public.accommodation_assignments AS PERMISSIVE FOR SELECT TO authenticated USING (((EXISTS ( SELECT 1
   FROM evacuees e
  WHERE ((e.group_id = accommodation_assignments.group_id) AND (e.auth_user_id = auth.uid())))) OR is_staff()));
CREATE POLICY "staff read barcodes" ON public.barcodes AS PERMISSIVE FOR SELECT TO authenticated USING (is_staff());
CREATE POLICY "evacuee read own barcode" ON public.barcodes AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM evacuees e
  WHERE ((e.evacuee_id = barcodes.evacuee_id) AND (e.auth_user_id = auth.uid())))));
CREATE POLICY "staff update barcodes" ON public.barcodes AS PERMISSIVE FOR UPDATE TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "staff manage scan logs" ON public.scan_logs AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "staff manage notifications" ON public.notifications AS PERMISSIVE FOR ALL TO authenticated USING (is_staff()) WITH CHECK (is_staff());
CREATE POLICY "users read own messages" ON public.messages AS PERMISSIVE FOR SELECT TO authenticated USING (((sender_id = auth.uid()) OR (receiver_id = auth.uid()) OR is_staff()));
CREATE POLICY "users send messages" ON public.messages AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK ((sender_id = auth.uid()));
CREATE POLICY "users manage own notification reads" ON public.notification_reads AS PERMISSIVE FOR ALL TO authenticated USING (((user_id = auth.uid()) OR is_staff())) WITH CHECK (((user_id = auth.uid()) OR is_staff()));
CREATE POLICY "phase7 audience notification read" ON public.notifications AS PERMISSIVE FOR SELECT TO authenticated USING ((is_staff() OR (recipient_id = auth.uid()) OR ((recipient_id IS NULL) AND (status = 'active'::text) AND ((audience = 'all'::text) OR ((audience = 'evacuees'::text) AND (current_user_role() = 'evacuee'::text)) OR ((audience = 'staff'::text) AND (current_user_role() = ANY (ARRAY['admin'::text, 'staff'::text])))))));
CREATE POLICY "staff read report exports" ON public.report_exports AS PERMISSIVE FOR SELECT TO authenticated USING (is_staff());
CREATE POLICY "staff insert report exports" ON public.report_exports AS PERMISSIVE FOR INSERT TO authenticated WITH CHECK (is_staff());
CREATE POLICY scansafe_admin_read_audit_events ON public.audit_events AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = 'admin'::text)))));
CREATE POLICY scansafe_evacuee_read_own_account ON public.evacuees AS PERMISSIVE FOR SELECT TO authenticated USING ((auth_user_id = auth.uid()));
CREATE POLICY scansafe_evacuee_read_own_active_barcode ON public.barcodes AS PERMISSIVE FOR SELECT TO authenticated USING (((status = 'active'::text) AND (EXISTS ( SELECT 1
   FROM evacuees e
  WHERE ((e.evacuee_id = barcodes.evacuee_id) AND (e.auth_user_id = auth.uid()) AND (e.approval_status = 'approved'::text))))));
CREATE POLICY scansafe_evacuee_read_own_assignment ON public.accommodation_assignments AS PERMISSIVE FOR SELECT TO authenticated USING (((assignment_status = 'active'::text) AND (EXISTS ( SELECT 1
   FROM evacuees e
  WHERE ((e.group_id = accommodation_assignments.group_id) AND (e.auth_user_id = auth.uid()))))));
CREATE POLICY scansafe_read_need_requests ON public.need_requests AS PERMISSIVE FOR SELECT TO authenticated USING (((owner_id = auth.uid()) OR is_staff()));
CREATE POLICY scansafe_read_need_request_items ON public.need_request_items AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM need_requests r
  WHERE ((r.request_id = need_request_items.request_id) AND ((r.owner_id = auth.uid()) OR is_staff())))));
CREATE POLICY scansafe_read_need_request_events ON public.need_request_events AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM need_requests r
  WHERE ((r.request_id = need_request_events.request_id) AND ((r.owner_id = auth.uid()) OR is_staff())))));
CREATE POLICY scansafe_admin_operations ON public.scansafe_operations AS PERMISSIVE FOR SELECT TO authenticated USING (scansafe_operations_is_admin());
CREATE POLICY scansafe_admin_stays ON public.scansafe_operation_stays AS PERMISSIVE FOR SELECT TO authenticated USING (scansafe_operations_is_admin());
CREATE POLICY scansafe_staff_stays_read ON public.scansafe_operation_stays AS PERMISSIVE FOR SELECT TO authenticated USING (COALESCE(is_staff(), false));
CREATE POLICY scansafe_staff_stay_history_read ON public.scansafe_stay_history AS PERMISSIVE FOR SELECT TO authenticated USING (COALESCE(is_staff(), false));
CREATE POLICY scansafe_owner_stay_history_read ON public.scansafe_stay_history AS PERMISSIVE FOR SELECT TO authenticated USING ((EXISTS ( SELECT 1
   FROM evacuees e
  WHERE ((e.group_id = scansafe_stay_history.group_id) AND (e.auth_user_id = auth.uid())))));
CREATE POLICY scansafe_staff_read_active_map_assignments ON public.accommodation_assignments AS PERMISSIVE FOR SELECT TO authenticated USING (((auth.uid() IS NOT NULL) AND COALESCE(is_staff(), false) AND (assignment_status = 'active'::text)));
CREATE POLICY scansafe_staff_read_conversation_archives ON public.scansafe_conversation_archives AS PERMISSIVE FOR SELECT TO authenticated USING (is_staff());
CREATE POLICY scansafe_staff_read_conversation_clears ON public.scansafe_conversation_clears AS PERMISSIVE FOR SELECT TO authenticated USING (is_staff());
CREATE POLICY scansafe_staff_read_registration_review_history ON public.scansafe_registration_review_history AS PERMISSIVE FOR SELECT TO authenticated USING (is_staff());
CREATE POLICY scansafe_suspended_staff_spaces_guard ON public.accommodation_spaces AS RESTRICTIVE FOR SELECT TO authenticated USING ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text));
CREATE POLICY scansafe_suspended_staff_shelters_guard ON public.shelters AS RESTRICTIVE FOR SELECT TO authenticated USING ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text));
CREATE POLICY scansafe_suspended_staff_messages_guard ON public.messages AS RESTRICTIVE FOR ALL TO authenticated USING ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text)) WITH CHECK ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text));
CREATE POLICY scansafe_suspended_staff_notifications_guard ON public.notifications AS RESTRICTIVE FOR ALL TO authenticated USING ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text)) WITH CHECK ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text));
CREATE POLICY scansafe_suspended_staff_reads_guard ON public.notification_reads AS RESTRICTIVE FOR ALL TO authenticated USING ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text)) WITH CHECK ((current_user_role() IS DISTINCT FROM 'suspended_staff'::text));
