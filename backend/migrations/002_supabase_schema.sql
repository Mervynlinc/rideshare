-- Neon port of the Supabase public schema.
--
-- Adapted from the live Supabase catalog (project cuzaaaukotasokgxqtpk):
--   * No Supabase RLS policies, realtime publication, pg_cron, pg_net, or
--     supabase_vault objects. Authorization must be enforced in the app/API.
--   * FKs that pointed at auth.users now point at public.users. All app user
--     ids match auth.users, so relational integrity is preserved.
--   * auth.uid() is kept as a compatibility shim for the SQL functions. It
--     reads request.jwt.claim.sub like Supabase did; no GoTrue/Auth is present.
--
-- The previous landing-page waitlist table is replaced by the Supabase shape.

DROP TABLE IF EXISTS public.waitlist CASCADE;

CREATE SCHEMA IF NOT EXISTS auth;

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;

CREATE TABLE public.universities (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  code varchar NOT NULL,
  name varchar NOT NULL,
  email_domain varchar NOT NULL,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT universities_pkey PRIMARY KEY (id),
  CONSTRAINT universities_code_unique UNIQUE (code)
);

CREATE TABLE public.users (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  email varchar NOT NULL,
  name varchar NOT NULL,
  gender varchar,
  university_id uuid,
  campus_short varchar NOT NULL,
  hostel varchar,
  verified boolean,
  verification_token varchar,
  verification_expires_at timestamp,
  trust_score numeric DEFAULT 0,
  rides_completed integer,
  rides_posted integer,
  rides_joined integer,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamp DEFAULT CURRENT_TIMESTAMP,
  last_active_at timestamp DEFAULT CURRENT_TIMESTAMP,
  avatar_url text,
  CONSTRAINT users_pkey PRIMARY KEY (id),
  CONSTRAINT users_email_unique UNIQUE (email),
  CONSTRAINT users_gender_check CHECK (gender IN ('Male', 'Female', 'Other')),
  CONSTRAINT users_university_id_foreign FOREIGN KEY (university_id)
    REFERENCES public.universities(id)
);

CREATE TABLE public.rides (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  poster_id uuid NOT NULL,
  university_id uuid NOT NULL,
  from_location varchar NOT NULL,
  to_location varchar NOT NULL,
  departure_type varchar NOT NULL,
  scheduled_date date,
  scheduled_time time,
  closes_at timestamp,
  seats_total integer NOT NULL,
  seats_taken integer,
  gender_preference varchar NOT NULL,
  mode varchar NOT NULL,
  status varchar NOT NULL DEFAULT 'active',
  posted_at timestamp DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamp DEFAULT CURRENT_TIMESTAMP,
  completed_at timestamp,
  cancelled_at timestamp,
  expires_at timestamp with time zone,
  CONSTRAINT rides_pkey PRIMARY KEY (id),
  CONSTRAINT rides_departure_type_check CHECK (departure_type IN ('immediate', 'scheduled')),
  CONSTRAINT rides_gender_preference_check CHECK (gender_preference IN ('same', 'any')),
  CONSTRAINT rides_mode_check CHECK (mode IN ('boda', 'cab')),
  CONSTRAINT rides_status_check CHECK (status IN ('active', 'full', 'completed', 'cancelled')),
  CONSTRAINT rides_poster_id_foreign FOREIGN KEY (poster_id) REFERENCES public.users(id),
  CONSTRAINT rides_university_id_foreign FOREIGN KEY (university_id) REFERENCES public.universities(id)
);

CREATE TABLE public.chats (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ride_id uuid NOT NULL,
  ride_from varchar NOT NULL,
  ride_to varchar NOT NULL,
  expires_at timestamp,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  last_message_at timestamp,
  poster_id uuid,
  CONSTRAINT chats_pkey PRIMARY KEY (id),
  CONSTRAINT chats_ride_id_unique UNIQUE (ride_id),
  CONSTRAINT chats_poster_id_fkey FOREIGN KEY (poster_id) REFERENCES public.users(id) ON DELETE CASCADE,
  CONSTRAINT chats_ride_id_foreign FOREIGN KEY (ride_id) REFERENCES public.rides(id)
);

CREATE TABLE public.ride_participants (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ride_id uuid NOT NULL,
  user_id uuid NOT NULL,
  status varchar NOT NULL DEFAULT 'pending',
  requested_at timestamp DEFAULT CURRENT_TIMESTAMP,
  accepted_at timestamp,
  declined_at timestamp,
  cancelled_at timestamp,
  completed_at timestamp,
  safety_pin_verified boolean,
  safety_pin_exchange_at timestamp,
  rating_given integer,
  rating_received integer,
  rating_comment text,
  safety_pin varchar,
  CONSTRAINT ride_participants_pkey PRIMARY KEY (id),
  CONSTRAINT ride_participants_status_check CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled', 'completed')),
  CONSTRAINT ride_participants_ride_id_user_id_unique UNIQUE (ride_id, user_id),
  CONSTRAINT ride_participants_ride_id_foreign FOREIGN KEY (ride_id) REFERENCES public.rides(id),
  CONSTRAINT ride_participants_user_id_foreign FOREIGN KEY (user_id) REFERENCES public.users(id)
);

CREATE TABLE public.join_requests (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ride_id uuid NOT NULL,
  requester_id uuid NOT NULL,
  status varchar NOT NULL DEFAULT 'pending',
  requested_at timestamp DEFAULT CURRENT_TIMESTAMP,
  responded_at timestamp,
  response_message text,
  CONSTRAINT join_requests_pkey PRIMARY KEY (id),
  CONSTRAINT join_requests_status_check CHECK (status IN ('pending', 'accepted', 'declined', 'cancelled')),
  CONSTRAINT join_requests_ride_id_requester_id_unique UNIQUE (ride_id, requester_id),
  CONSTRAINT join_requests_requester_id_foreign FOREIGN KEY (requester_id) REFERENCES public.users(id),
  CONSTRAINT join_requests_ride_id_foreign FOREIGN KEY (ride_id) REFERENCES public.rides(id)
);

CREATE TABLE public.messages (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  chat_id uuid NOT NULL,
  sender_id uuid NOT NULL,
  text text NOT NULL,
  "timestamp" timestamp DEFAULT CURRENT_TIMESTAMP,
  read_at timestamp,
  deleted_at timestamp,
  CONSTRAINT messages_pkey PRIMARY KEY (id),
  CONSTRAINT messages_chat_id_foreign FOREIGN KEY (chat_id) REFERENCES public.chats(id),
  CONSTRAINT messages_sender_id_foreign FOREIGN KEY (sender_id) REFERENCES public.users(id)
);

CREATE TABLE public.notifications (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  type varchar NOT NULL,
  icon varchar,
  title varchar NOT NULL,
  description text,
  action_url varchar,
  metadata jsonb,
  read boolean,
  read_at timestamp,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT notifications_pkey PRIMARY KEY (id),
  CONSTRAINT notifications_type_check CHECK (type IN ('success', 'warning', 'error', 'info')),
  CONSTRAINT notifications_user_id_foreign FOREIGN KEY (user_id) REFERENCES public.users(id)
);

CREATE TABLE public.ratings (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ride_id uuid NOT NULL,
  rater_id uuid NOT NULL,
  rated_user_id uuid NOT NULL,
  rating integer NOT NULL,
  comment text,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT ratings_pkey PRIMARY KEY (id),
  CONSTRAINT ratings_ride_id_rater_id_rated_user_id_unique UNIQUE (ride_id, rater_id, rated_user_id),
  CONSTRAINT ratings_rated_user_id_foreign FOREIGN KEY (rated_user_id) REFERENCES public.users(id),
  CONSTRAINT ratings_rater_id_foreign FOREIGN KEY (rater_id) REFERENCES public.users(id),
  CONSTRAINT ratings_ride_id_foreign FOREIGN KEY (ride_id) REFERENCES public.rides(id)
);

CREATE TABLE public.blocked_users (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  blocker_id uuid NOT NULL,
  blocked_id uuid NOT NULL,
  reason text,
  blocked_at timestamp DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT blocked_users_pkey PRIMARY KEY (id),
  CONSTRAINT blocked_users_blocker_id_blocked_id_unique UNIQUE (blocker_id, blocked_id),
  CONSTRAINT blocked_users_blocked_id_foreign FOREIGN KEY (blocked_id) REFERENCES public.users(id),
  CONSTRAINT blocked_users_blocker_id_foreign FOREIGN KEY (blocker_id) REFERENCES public.users(id)
);

CREATE TABLE public.notification_preferences (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  push_enabled boolean DEFAULT true,
  ride_requests boolean DEFAULT true,
  ride_updates boolean DEFAULT true,
  messages boolean DEFAULT true,
  safety_alerts boolean DEFAULT true,
  promotional boolean DEFAULT false,
  ratings boolean DEFAULT true,
  updated_at timestamp with time zone DEFAULT now(),
  CONSTRAINT notification_preferences_pkey PRIMARY KEY (id),
  CONSTRAINT notification_preferences_user_id_key UNIQUE (user_id),
  CONSTRAINT notification_preferences_user_id_fkey FOREIGN KEY (user_id)
    REFERENCES public.users(id) ON DELETE CASCADE
);

CREATE TABLE public.push_tokens (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  token text NOT NULL,
  CONSTRAINT push_tokens_pkey PRIMARY KEY (id),
  CONSTRAINT push_tokens_user_id_token_key UNIQUE (user_id, token),
  CONSTRAINT push_tokens_user_id_fkey FOREIGN KEY (user_id)
    REFERENCES public.users(id) ON DELETE CASCADE
);

CREATE TABLE public.ride_verifications (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  ride_id uuid NOT NULL,
  verifier_id uuid NOT NULL,
  verified_user_id uuid NOT NULL,
  verified_at timestamp with time zone DEFAULT now(),
  CONSTRAINT ride_verifications_pkey PRIMARY KEY (id),
  CONSTRAINT ride_verifications_ride_id_verifier_id_verified_user_id_key
    UNIQUE (ride_id, verifier_id, verified_user_id),
  CONSTRAINT ride_verifications_ride_id_fkey FOREIGN KEY (ride_id)
    REFERENCES public.rides(id) ON DELETE CASCADE,
  CONSTRAINT ride_verifications_verified_user_id_fkey FOREIGN KEY (verified_user_id)
    REFERENCES public.users(id) ON DELETE CASCADE,
  CONSTRAINT ride_verifications_verifier_id_fkey FOREIGN KEY (verifier_id)
    REFERENCES public.users(id) ON DELETE CASCADE
);

CREATE TABLE public.ride_alerts (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  university_id uuid NOT NULL,
  from_location text,
  to_location text,
  active boolean NOT NULL DEFAULT true,
  created_at timestamp with time zone DEFAULT now(),
  CONSTRAINT ride_alerts_pkey PRIMARY KEY (id),
  CONSTRAINT ride_alerts_university_id_fkey FOREIGN KEY (university_id)
    REFERENCES public.universities(id) ON DELETE CASCADE,
  CONSTRAINT ride_alerts_user_id_fkey FOREIGN KEY (user_id)
    REFERENCES public.users(id) ON DELETE CASCADE
);

CREATE TABLE public.ride_history (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  ride_id uuid NOT NULL,
  date date NOT NULL,
  from_location varchar NOT NULL,
  to_location varchar NOT NULL,
  poster_id uuid NOT NULL,
  poster_name varchar NOT NULL,
  rating integer,
  mode varchar NOT NULL,
  was_poster boolean NOT NULL,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT ride_history_pkey PRIMARY KEY (id),
  CONSTRAINT ride_history_mode_check CHECK (mode IN ('boda', 'cab')),
  CONSTRAINT ride_history_poster_id_foreign FOREIGN KEY (poster_id) REFERENCES public.users(id),
  CONSTRAINT ride_history_ride_id_foreign FOREIGN KEY (ride_id) REFERENCES public.rides(id),
  CONSTRAINT ride_history_user_id_foreign FOREIGN KEY (user_id) REFERENCES public.users(id)
);

CREATE TABLE public.saved_filters (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL,
  name varchar NOT NULL,
  gender_preference varchar,
  departure_type varchar,
  max_wait_time integer,
  min_seats integer,
  min_trust_score numeric,
  mode varchar,
  created_at timestamp DEFAULT CURRENT_TIMESTAMP,
  updated_at timestamp DEFAULT CURRENT_TIMESTAMP,
  CONSTRAINT saved_filters_pkey PRIMARY KEY (id),
  CONSTRAINT saved_filters_departure_type_check CHECK (departure_type IN ('immediate', 'scheduled')),
  CONSTRAINT saved_filters_gender_preference_check CHECK (gender_preference IN ('same', 'any')),
  CONSTRAINT saved_filters_mode_check CHECK (mode IN ('boda', 'cab')),
  CONSTRAINT saved_filters_user_id_foreign FOREIGN KEY (user_id) REFERENCES public.users(id)
);

CREATE TABLE public.waitlist (
  id uuid NOT NULL DEFAULT gen_random_uuid(),
  name text NOT NULL,
  email text NOT NULL,
  university text,
  excited_about text,
  consent boolean DEFAULT false,
  is_active boolean DEFAULT true,
  created_at timestamp with time zone DEFAULT now(),
  CONSTRAINT waitlist_pkey PRIMARY KEY (id),
  CONSTRAINT waitlist_email_key UNIQUE (email)
);

CREATE INDEX IF NOT EXISTS blocked_users_blocked_id_index ON public.blocked_users USING btree (blocked_id);
CREATE INDEX IF NOT EXISTS blocked_users_blocker_id_index ON public.blocked_users USING btree (blocker_id);
CREATE INDEX IF NOT EXISTS chats_expires_at_index ON public.chats USING btree (expires_at);
CREATE INDEX IF NOT EXISTS idx_chats_poster ON public.chats USING btree (poster_id);
CREATE INDEX IF NOT EXISTS join_requests_requester_id_index ON public.join_requests USING btree (requester_id);
CREATE INDEX IF NOT EXISTS join_requests_ride_id_index ON public.join_requests USING btree (ride_id);
CREATE INDEX IF NOT EXISTS join_requests_status_index ON public.join_requests USING btree (status);
CREATE INDEX IF NOT EXISTS messages_chat_id_index ON public.messages USING btree (chat_id);
CREATE INDEX IF NOT EXISTS messages_chat_id_read_at_index ON public.messages USING btree (chat_id, read_at);
CREATE INDEX IF NOT EXISTS messages_sender_id_index ON public.messages USING btree (sender_id);
CREATE INDEX IF NOT EXISTS messages_timestamp_index ON public.messages USING btree ("timestamp");
CREATE INDEX IF NOT EXISTS idx_notification_preferences_user_id ON public.notification_preferences USING btree (user_id);
CREATE INDEX IF NOT EXISTS notifications_created_at_index ON public.notifications USING btree (created_at);
CREATE INDEX IF NOT EXISTS notifications_type_index ON public.notifications USING btree (type);
CREATE INDEX IF NOT EXISTS notifications_user_id_index ON public.notifications USING btree (user_id);
CREATE INDEX IF NOT EXISTS notifications_user_id_read_index ON public.notifications USING btree (user_id, read);
CREATE INDEX IF NOT EXISTS idx_push_tokens_token ON public.push_tokens USING btree (token);
CREATE INDEX IF NOT EXISTS idx_push_tokens_user_id ON public.push_tokens USING btree (user_id);
CREATE INDEX IF NOT EXISTS ratings_created_at_index ON public.ratings USING btree (created_at);
CREATE INDEX IF NOT EXISTS ratings_rated_user_id_index ON public.ratings USING btree (rated_user_id);
CREATE INDEX IF NOT EXISTS ratings_rater_id_index ON public.ratings USING btree (rater_id);
CREATE INDEX IF NOT EXISTS ratings_ride_id_index ON public.ratings USING btree (ride_id);
CREATE INDEX IF NOT EXISTS idx_ride_alerts_university ON public.ride_alerts USING btree (university_id);
CREATE INDEX IF NOT EXISTS idx_ride_alerts_user ON public.ride_alerts USING btree (user_id);
CREATE INDEX IF NOT EXISTS ride_history_date_index ON public.ride_history USING btree (date);
CREATE INDEX IF NOT EXISTS ride_history_rating_index ON public.ride_history USING btree (rating);
CREATE INDEX IF NOT EXISTS ride_history_user_id_index ON public.ride_history USING btree (user_id);
CREATE INDEX IF NOT EXISTS ride_participants_rating_received_index ON public.ride_participants USING btree (rating_received);
CREATE INDEX IF NOT EXISTS ride_participants_ride_id_index ON public.ride_participants USING btree (ride_id);
CREATE INDEX IF NOT EXISTS ride_participants_status_index ON public.ride_participants USING btree (status);
CREATE INDEX IF NOT EXISTS ride_participants_user_id_index ON public.ride_participants USING btree (user_id);
CREATE INDEX IF NOT EXISTS rides_departure_type_index ON public.rides USING btree (departure_type);
CREATE INDEX IF NOT EXISTS rides_posted_at_index ON public.rides USING btree (posted_at);
CREATE INDEX IF NOT EXISTS rides_poster_id_index ON public.rides USING btree (poster_id);
CREATE INDEX IF NOT EXISTS rides_scheduled_date_scheduled_time_index ON public.rides USING btree (scheduled_date, scheduled_time);
CREATE INDEX IF NOT EXISTS rides_status_index ON public.rides USING btree (status);
CREATE INDEX IF NOT EXISTS rides_university_id_index ON public.rides USING btree (university_id);
CREATE INDEX IF NOT EXISTS saved_filters_user_id_index ON public.saved_filters USING btree (user_id);
CREATE INDEX IF NOT EXISTS users_trust_score_index ON public.users USING btree (trust_score);
CREATE INDEX IF NOT EXISTS users_university_id_index ON public.users USING btree (university_id);
CREATE INDEX IF NOT EXISTS users_verified_index ON public.users USING btree (verified);
CREATE INDEX IF NOT EXISTS waitlist_email_idx ON public.waitlist USING btree (email);
CREATE INDEX IF NOT EXISTS waitlist_is_active_idx ON public.waitlist USING btree (is_active);

CREATE OR REPLACE FUNCTION public.update_updated_at_column()
RETURNS trigger
LANGUAGE plpgsql
AS $function$BEGIN NEW.updated_at = NOW(); RETURN NEW; END;$function$;

CREATE OR REPLACE FUNCTION public.recalculate_trust_score()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
BEGIN
  UPDATE public.users
  SET trust_score = (
    SELECT COALESCE(AVG(rating)::DECIMAL(3,2), 0)
    FROM public.ratings
    WHERE rated_user_id = users.id
  )
  WHERE id IN (NEW.rater_id, NEW.rated_user_id);
  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.handle_new_join_request()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
AS $function$
DECLARE
  ride_record RECORD;
  requester_record RECORD;
  existing_chat UUID;
BEGIN
  IF NEW.status != 'pending' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO ride_record FROM rides WHERE id = NEW.ride_id;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  SELECT id, name INTO requester_record FROM users WHERE id = NEW.requester_id;
  IF NOT FOUND THEN
    RETURN NEW;
  END IF;

  SELECT id INTO existing_chat
  FROM chats
  WHERE ride_id = NEW.ride_id;

  IF existing_chat IS NULL THEN
    INSERT INTO chats (ride_id, ride_from, ride_to, poster_id, last_message_at)
    VALUES (
      NEW.ride_id,
      ride_record.from_location,
      ride_record.to_location,
      ride_record.poster_id,
      NOW()
    );
    existing_chat := (SELECT id FROM chats WHERE ride_id = NEW.ride_id);
  END IF;

  INSERT INTO notifications (user_id, type, icon, title, description, action_url, read)
  VALUES (
    ride_record.poster_id,
    'success',
    'person-add',
    'New Join Request',
    requester_record.name || ' wants to join your ride to ' || ride_record.to_location,
    '/chat/' || existing_chat,
    false
  );

  RETURN NEW;
END;
$function$;

CREATE OR REPLACE FUNCTION public.is_ride_participant(ride_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE SECURITY DEFINER
SET search_path TO 'public'
AS $function$
  SELECT EXISTS (
    SELECT 1 FROM ride_participants
    WHERE ride_participants.ride_id = $1 AND user_id = auth.uid()
  );
$function$;

CREATE OR REPLACE FUNCTION public.cancel_ride(p_ride_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_poster_id UUID;
BEGIN
  SELECT poster_id INTO v_poster_id FROM public.rides WHERE id = p_ride_id;
  IF v_poster_id IS NULL THEN
    RETURN FALSE;
  END IF;
  IF v_poster_id != auth.uid() THEN
    RETURN FALSE;
  END IF;
  UPDATE public.rides
  SET status = 'cancelled', cancelled_at = NOW(), updated_at = NOW()
  WHERE id = p_ride_id AND poster_id = auth.uid();
  RETURN FOUND;
END;
$function$;

CREATE OR REPLACE FUNCTION public.complete_ride(p_ride_id uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_total_participants INTEGER;
  v_verified_participants INTEGER;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.ride_participants
    WHERE ride_id = p_ride_id AND user_id = auth.uid()
  ) THEN
    RETURN FALSE;
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.rides
    WHERE id = p_ride_id AND status = 'active'
  ) THEN
    RETURN FALSE;
  END IF;

  SELECT COUNT(*) INTO v_total_participants
  FROM public.ride_participants
  WHERE ride_id = p_ride_id AND status = 'accepted';

  SELECT COUNT(*) INTO v_verified_participants
  FROM public.ride_participants
  WHERE ride_id = p_ride_id AND status = 'accepted' AND safety_pin_verified = TRUE;

  IF v_verified_participants < v_total_participants OR v_total_participants < 1 THEN
    RETURN FALSE;
  END IF;

  UPDATE public.rides
  SET
    status = 'completed',
    completed_at = NOW(),
    updated_at = NOW()
  WHERE id = p_ride_id;

  UPDATE public.ride_participants
  SET
    status = 'completed',
    completed_at = NOW()
  WHERE ride_id = p_ride_id AND status = 'accepted';

  UPDATE public.users
  SET rides_completed = rides_completed + 1
  WHERE id IN (
    SELECT user_id FROM public.ride_participants
    WHERE ride_id = p_ride_id AND status = 'completed'
  );

  RETURN TRUE;
END;
$function$;

CREATE OR REPLACE FUNCTION public.get_waitlist_count()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$ BEGIN RETURN ( SELECT COUNT(*)::INTEGER FROM waitlist WHERE is_active = true ); END; $function$;

CREATE TRIGGER on_new_join_request
  AFTER INSERT ON public.join_requests
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_join_request();

CREATE TRIGGER update_notification_preferences_updated_at
  BEFORE UPDATE ON public.notification_preferences
  FOR EACH ROW EXECUTE FUNCTION public.update_updated_at_column();

CREATE TRIGGER on_rating_inserted
  AFTER INSERT ON public.ratings
  FOR EACH ROW EXECUTE FUNCTION public.recalculate_trust_score();
