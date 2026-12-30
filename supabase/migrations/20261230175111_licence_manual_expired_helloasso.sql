begin;
-- Retire only locally expired, unconfirmed HelloAsso attempts when recording a manual receipt.
CREATE OR REPLACE FUNCTION public.admin_set_licence_manual_payment(target_club_id uuid, target_request_id uuid, target_action text, target_method text, target_paid_on date, target_note text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.licence_requests%rowtype; paid public.payments%rowtype; document_present boolean; note_value text:=nullif(btrim(target_note),'');
begin
 if not pilotoki_private.can_manage_manual_licences(target_club_id) then raise exception 'Accès refusé' using errcode='42501'; end if;
 select * into r from public.licence_requests where id=target_request_id and club_id=target_club_id for update;
 if r.id is null then raise exception 'Dossier introuvable' using errcode='42501'; end if;
 if r.status in ('approved','licensed','cancelled') then raise exception 'Dossier clôturé ou validé : modification impossible' using errcode='P0001'; end if;
 if length(coalesce(note_value,''))>500 then raise exception 'Note trop longue (500 caractères maximum)' using errcode='22023'; end if;
 -- Fail rather than wait on an in-flight provider webhook (opposite lock order).
 perform 1 from public.payments where licence_request_id=r.id for update nowait;
 select * into paid from public.payments where licence_request_id=r.id and status='paid';
 select r.document_path is not null and r.document_uploaded_at is not null and exists(
   select 1 from storage.objects o where o.bucket_id='licence-documents' and o.name=r.document_path and o.metadata->>'mimetype'=r.document_mime_type)
 into document_present;
 if target_action='record' then
   if paid.id is not null then
     if paid.provider='manual' then return; end if;
     raise exception 'Un règlement existe déjà : aucun paiement en ligne ne sera modifié' using errcode='P0001';
   end if;
   if target_method is null or target_method not in ('cash','cheque','transfer','other') or target_paid_on is null or target_paid_on>(now() at time zone 'Europe/Paris')::date or r.amount_cents<=0 then raise exception 'Mode, date ou montant de règlement invalide' using errcode='22023'; end if;
   update public.payments p
   set status='expired', updated_at=now(),
       metadata=p.metadata||jsonb_build_object('manual_expired_at',now(),'manual_expired_by',auth.uid(),'manual_expiry_reason','local_checkout_expired_without_provider_evidence')
   where p.licence_request_id=r.id and p.payment_context='licence'
     and p.provider='helloasso' and p.status='pending' and p.expires_at<=now()
     and p.paid_at is null and p.refunded_at is null
     and p.provider_order_id is null and p.provider_payment_id is null
     and not exists(select 1 from public.payment_events e where e.payment_id=p.id);
   if exists(select 1 from public.payments where licence_request_id=r.id and status in ('pending','authorized')) then
     raise exception 'Un paiement en ligne est en cours de traitement. Vérifiez son statut avant de saisir un règlement hors application.' using errcode='P0001';
   end if;
   insert into public.payments(licence_request_id,payment_context,payer_profile_id,provider,status,amount_cents,paid_at,metadata)
   values(r.id,'licence',r.profile_id,'manual','paid',r.amount_cents,target_paid_on::timestamp at time zone 'Europe/Paris',
     jsonb_build_object('manual_method',target_method,'manual_recorded_by',auth.uid(),'manual_recorded_at',now(),'manual_paid_on',target_paid_on,'manual_note',note_value));
   update public.licence_requests set status=case when r.status='document_rejected' then r.status when document_present then 'ready_for_review'::public.licence_request_status else 'pending_documents'::public.licence_request_status end,updated_at=now() where id=r.id;
 elsif target_action='cancel' then
   if paid.id is null or paid.provider<>'manual' or note_value is null then raise exception 'Seule une saisie hors application peut être annulée, avec un motif' using errcode='22023'; end if;
   update public.payments set status='cancelled',metadata=metadata||jsonb_build_object('manual_cancelled_by',auth.uid(),'manual_cancelled_at',now(),'manual_cancel_reason',note_value),updated_at=now() where id=paid.id;
   update public.licence_requests set status=case when r.status='document_rejected' then r.status when document_present then 'pending_payment'::public.licence_request_status else 'pending_documents'::public.licence_request_status end,updated_at=now() where id=r.id;
 else raise exception 'Action inconnue' using errcode='22023';
 end if;
end $function$;
commit;
