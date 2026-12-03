-- بعد أن تسجّل حسابك في الموقع أول مرة، شغّل هذا السطر مرة واحدة في Supabase > SQL Editor
-- (غيّر البريد إلى بريدك). يجعل حسابك مديراً.
update public.profiles set role='admin'
where user_id=(select id from auth.users where email='ضع-بريدك-هنا@example.com');
