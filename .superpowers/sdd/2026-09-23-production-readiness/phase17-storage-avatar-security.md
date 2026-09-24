# Phase 17 — Storage/avatar security

Status: **Complete with a bounded residual limitation**

## Verified controls

- The `ride-avatars` bucket is private.
- Every user is restricted to the canonical `<auth.uid()>/avatar.jpg` object for insert, update, delete, and owner read.
- Other authenticated users can read only that canonical object and only while they share a non-ended ride with its owner.
- The backend accepts only the authenticated user's canonical avatar path.
- The bucket limit is 2 MiB and allowed MIME types are JPEG and PNG.
- The official app decodes the selected bytes as an image, fixes orientation, strips EXIF/ICC/text metadata, resizes to at most 512 px, re-encodes as JPEG, then enforces the 2 MiB limit.
- Invalid downloaded image data fails safely to initials instead of breaking the map.

## Verification

The avatar repository suite passes 19 tests. The existing pgTAP policy test covers owner-only mutation, shared-ride read, unrelated-rider denial, ended-ride denial, membership-removal denial, and canonical-path enforcement. Read-only inspection confirmed the policies and bucket limits are deployed on the live Supabase project.

## Residual limitation

Supabase Storage validates declared MIME type and size but does not inspect image bytes in these RLS policies. A malicious authenticated client bypassing the official app could store spoofed bytes, but only in its single private 2 MiB canonical avatar slot; rendering rejects undecodable content. Eliminating this limitation would require moving uploads behind a server-side image decoder rather than direct Storage upload.
