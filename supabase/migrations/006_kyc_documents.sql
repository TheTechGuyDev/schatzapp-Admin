-- =============================================================================
-- SchatzApp Admin Panel · Migration 006 · KYC documents for reviewers
--
-- The kyc-documents bucket is private. Admins with kyc.view (and MFA) may
-- read the files so the panel can make short-lived signed links (5 minutes).
-- Nobody else gains access; users keep their existing own-file rules.
-- =============================================================================
drop policy if exists admin_kyc_documents_read on storage.objects;
create policy admin_kyc_documents_read on storage.objects
  for select to authenticated
  using (bucket_id = 'kyc-documents' and public.admin_has_perm('kyc.view'));
