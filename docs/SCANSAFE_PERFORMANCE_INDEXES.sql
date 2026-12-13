-- Production applied; do not rerun. No table data or permissions changed.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='20s';
CREATE INDEX scansafe_messages_sender_sent_idx ON public.messages(sender_id,sent_at DESC);
CREATE INDEX scansafe_messages_receiver_sent_idx ON public.messages(receiver_id,sent_at DESC);
CREATE INDEX scansafe_assignments_space_status_idx ON public.accommodation_assignments(space_id,assignment_status);
CREATE INDEX scansafe_member_visits_assignment_idx ON scansafe_private.member_visits(assignment_id);
CREATE INDEX scansafe_member_visits_person_arrival_idx ON scansafe_private.member_visits(person_id,arrived_at DESC);
CREATE INDEX scansafe_push_jobs_owner_status_idx ON scansafe_private.announcement_push_jobs(owner_id,status);
COMMIT;