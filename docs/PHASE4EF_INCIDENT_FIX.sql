-- Resolve local incident ID vs profiles.id ambiguity.
do $$ declare d text;begin
 select pg_get_functiondef('scansafe_private.create_shelter_incident(bigint,text,text)'::regprocedure) into d;
 if strpos(d,'from public.profiles where id=auth.uid()')=0 then raise exception 'Expected marker missing';end if;
 execute replace(d,'from public.profiles where id=auth.uid()','from public.profiles p where p.id=auth.uid()');
end$$;
notify pgrst,'reload schema';
