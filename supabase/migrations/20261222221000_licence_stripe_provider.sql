-- Extend the existing provider enum in a separate transaction.
alter type public.payment_provider add value if not exists 'stripe';
