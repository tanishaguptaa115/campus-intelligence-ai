-- Synthetic logical account only. No real account number or bank connection.
insert into public.finance_bank_accounts(id,organization_id,code,label)
values('77777777-7777-4777-8777-777777777777','11111111-1111-4111-8111-111111111111','DEMO','Synthetic Demo Bank')
on conflict(id) do nothing;