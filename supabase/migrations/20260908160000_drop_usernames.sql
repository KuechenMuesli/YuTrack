-- Benutzernamen wieder heraus. Ein eindeutiger Name zwingt zu Verfuegbarkeitspruefungen,
-- Namensvorschlaegen und einem Suchweg -- gebraucht wurde er nur, um jemanden einzuladen, und das
-- geht ueber den Link genauso. Was bleibt, ist der Anzeigename: er darf doppelt vorkommen, echt
-- oder ausgedacht sein.

drop function if exists public.invite_user_by_username(uuid, text, text);
drop function if exists public.find_profile_by_username(text);
drop function if exists public.is_username_available(text);

drop index if exists public.profiles_username_key;

alter table public.profiles
    drop constraint if exists profiles_username_format;

alter table public.profiles
    drop column if exists username;
