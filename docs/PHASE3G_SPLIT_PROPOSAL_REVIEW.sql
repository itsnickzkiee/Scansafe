-- Include saved proposal placements in authorized review responses; avoid ambiguous variable names.
do $$
declare d text;
begin
 select pg_get_functiondef('scansafe_private.split_proposal_packet(bigint)'::regprocedure) into d;
 if strpos(d,'''snapshot_matches'',p.snapshot_token=md5(packet::text)')=0 then raise exception 'Proposal response marker missing';end if;
 execute replace(d,'''snapshot_matches'',p.snapshot_token=md5(packet::text)','''snapshot_matches'',p.snapshot_token=md5(packet::text),''placements'',p.placements,''reason'',p.reason');
 select pg_get_functiondef('scansafe_private.save_split_proposal(bigint,text,jsonb,text,boolean)'::regprocedure) into d;
 if strpos(d,'household_split_proposals.reason=save_split_proposal.reason')=0 then raise exception 'Proposal save marker missing';end if;
 d:=replace(d,'reason text:=btrim','v_reason text:=btrim');
 d:=replace(d,'length(reason)','length(v_reason)');
 d:=replace(d,'household_split_proposals.reason=save_split_proposal.reason','household_split_proposals.reason=v_reason');
 d:=replace(d,'p_review_token,reason,clean,true','p_review_token,v_reason,clean,true');
 execute d;
end$$;
notify pgrst,'reload schema';
