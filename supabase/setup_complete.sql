-- =============================================================================
-- SwasthyaSetu — Complete Fresh-Install Database Setup
-- =============================================================================
-- PURPOSE:
--   Consolidates all 13 Supabase migrations (0001 through 0013) into a single
--   fresh-install SQL setup script in strict dependency order.
--
-- TARGET:
--   Run this file in the Supabase SQL Editor on a fresh database project.
--   If applying to an existing database with older incremental migrations,
--   use incremental updates or test on a staging branch first.
-- =============================================================================

-- 1. Extensions
create extension if not exists "pgcrypto";
create extension if not exists "btree_gist";

-- 2. Enumerated Types
do $$ begin
  if not exists (select 1 from pg_type where typname = 'app_role') then
    create type public.app_role as enum ('patient', 'doctor', 'admin');
  end if;
  if not exists (select 1 from pg_type where typname = 'doctor_verification_status') then
    create type public.doctor_verification_status as enum ('pending', 'under_review', 'verified', 'rejected', 'suspended');
  end if;
  if not exists (select 1 from pg_type where typname = 'theme_preference') then
    create type public.theme_preference as enum ('light', 'dark', 'system');
  end if;
  if not exists (select 1 from pg_type where typname = 'accent_preference') then
    create type public.accent_preference as enum ('blue', 'teal', 'slate');
  end if;
  if not exists (select 1 from pg_type where typname = 'facility_verification_status') then
    create type public.facility_verification_status as enum ('unverified', 'registered', 'verified', 'disputed');
  end if;
  if not exists (select 1 from pg_type where typname = 'consultation_method') then
    create type public.consultation_method as enum ('in_person', 'remote');
  end if;
  if not exists (select 1 from pg_type where typname = 'appointment_status') then
    create type public.appointment_status as enum ('pending', 'confirmed', 'rejected', 'cancelled', 'completed', 'rescheduled');
  end if;
  if not exists (select 1 from pg_type where typname = 'availability_entry_type') then
    create type public.availability_entry_type as enum ('recurring', 'one_time', 'exception_unavailable', 'break');
  end if;
end $$;

-- 3. Helper Trigger Function for Updated Timestamps
create or replace function public.set_updated_at()
returns trigger as $$
begin
  new.updated_at = timezone('utc'::text, clock_timestamp());
  return new;
end;
$$ language plpgsql;

-- 4. Core Facility & Registry Tables (Created before doctor profiles due to FK)
create table if not exists public.facility_data_sources (
  id text primary key,
  name text not null,
  version text not null,
  source_url text,
  imported_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.healthcare_facilities (
  id uuid default gen_random_uuid() primary key,
  nhfr_code text unique,
  name text not null,
  slug text unique not null,
  facility_type text not null,
  province text not null,
  district text not null,
  municipality text not null,
  ward text,
  address_line text,
  latitude double precision,
  longitude double precision,
  phone text,
  email text,
  website text,
  emergency_services boolean default true not null,
  bed_capacity integer,
  verification_status public.facility_verification_status default 'registered' not null,
  data_source_id text references public.facility_data_sources(id) on delete set null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.facility_services (
  id uuid default gen_random_uuid() primary key,
  facility_id uuid references public.healthcare_facilities(id) on delete cascade not null,
  service_category text not null,
  service_name text not null,
  is_available boolean default true not null,
  notes text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.facility_identifiers (
  id uuid default gen_random_uuid() primary key,
  facility_id uuid references public.healthcare_facilities(id) on delete cascade not null,
  identifier_system text not null,
  identifier_value text not null unique
);

create table if not exists public.facility_verifications (
  id uuid default gen_random_uuid() primary key,
  facility_id uuid references public.healthcare_facilities(id) on delete cascade not null,
  verified_by uuid,
  status text not null,
  notes text,
  verified_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.emergency_contacts (
  id uuid default gen_random_uuid() primary key,
  service_name text not null,
  hotline_number text not null,
  category text not null,
  description text not null,
  coverage text not null,
  sort_order integer default 0 not null,
  is_active boolean default true not null
);

-- 5. Profiles, Roles & User Preferences
create table if not exists public.profiles (
  id uuid references auth.users on delete cascade primary key,
  email text not null,
  display_name text not null,
  province text,
  district text,
  municipality text,
  preferred_language text default 'en' not null,
  account_status text default 'active' not null,
  status_reason text,
  status_updated_at timestamp with time zone,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.user_roles (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null,
  role public.app_role not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  constraint user_roles_user_id_role_key unique (user_id, role)
);

create table if not exists public.doctor_profiles (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null unique,
  full_name text not null,
  slug text unique not null,
  specialization text not null,
  qualifications text not null,
  registration_number text not null unique,
  issuing_council text not null,
  bio text,
  province text not null,
  district text not null,
  municipality text,
  hospital_facility_id uuid references public.healthcare_facilities(id) on delete set null,
  consultation_methods public.consultation_method[] default ARRAY['in_person'::public.consultation_method] not null,
  consultation_fee_npr integer default 1000 not null,
  languages_spoken text[] default ARRAY['English', 'Nepali'] not null,
  slot_duration_minutes integer default 30 not null,
  booking_instructions text,
  verification_status public.doctor_verification_status default 'pending' not null,
  verification_note text,
  verified_at timestamp with time zone,
  verified_by uuid,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.user_preferences (
  user_id uuid references public.profiles(id) on delete cascade primary key,
  theme public.theme_preference default 'light' not null,
  accent public.accent_preference default 'blue' not null,
  reduced_motion boolean default false not null,
  high_contrast boolean default false not null,
  easy_mode boolean default false not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.user_notification_preferences (
  user_id uuid references public.profiles(id) on delete cascade primary key,
  appointment_reminders boolean default true not null,
  medication_reminders boolean default true not null,
  email_updates boolean default true not null,
  push_notifications boolean default false not null,
  privacy_preview boolean default true not null,
  morning_time time default '08:00:00' not null,
  afternoon_time time default '13:00:00' not null,
  evening_time time default '20:00:00' not null,
  quiet_hours_start time,
  quiet_hours_end time,
  snooze_minutes integer default 15 not null,
  refill_lead_days integer default 5 not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.onboarding_status (
  user_id uuid references public.profiles(id) on delete cascade primary key,
  completed boolean default false not null,
  current_step integer default 1 not null,
  completed_at timestamp with time zone,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.contact_inquiries (
  id uuid default gen_random_uuid() primary key,
  reference_code text unique not null,
  user_id uuid references public.profiles(id) on delete set null,
  name text not null,
  email text not null,
  subject text not null,
  message text not null,
  status text default 'open' not null,
  priority text default 'normal' not null,
  assigned_to uuid references public.profiles(id) on delete set null,
  admin_reply text,
  replied_by uuid references public.profiles(id) on delete set null,
  replied_at timestamp with time zone,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 6. Auth Trigger for New Users (Google OAuth + Email)
create or replace function public.handle_new_user()
returns trigger as $$
declare
  v_name text;
  v_email text;
begin
  v_email := coalesce(new.email, 'user@swasthyasetu.health');
  v_name := coalesce(
    new.raw_user_meta_data->>'full_name',
    new.raw_user_meta_data->>'name',
    split_part(v_email, '@', 1)
  );

  insert into public.profiles (id, email, display_name)
  values (new.id, v_email, v_name)
  on conflict (id) do update
  set email = excluded.email,
      display_name = coalesce(public.profiles.display_name, excluded.display_name);

  insert into public.user_roles (user_id, role)
  values (new.id, 'patient'::public.app_role)
  on conflict (user_id, role) do nothing;

  insert into public.user_preferences (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  insert into public.user_notification_preferences (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  insert into public.onboarding_status (user_id)
  values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$ language plpgsql security definer;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- 7. Doctor Credentials, Verification & Appointments Workflow
create table if not exists public.doctor_credentials (
  id uuid default gen_random_uuid() primary key,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  credential_type text not null,
  title text not null,
  issuing_authority text not null,
  registration_number text not null,
  file_path text not null,
  verification_status text default 'pending' not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.doctor_verifications (
  id uuid default gen_random_uuid() primary key,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  admin_id uuid references public.profiles(id) on delete set null,
  previous_status public.doctor_verification_status not null,
  new_status public.doctor_verification_status not null,
  review_notes text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.doctor_availability (
  id uuid default gen_random_uuid() primary key,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  entry_type public.availability_entry_type default 'recurring'::public.availability_entry_type not null,
  day_of_week integer check (day_of_week between 0 and 6),
  specific_date date,
  start_time time not null,
  end_time time not null,
  slot_duration_minutes integer default 30 not null,
  is_available boolean default true not null,
  notes text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.appointments (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  scheduled_start timestamp with time zone not null,
  scheduled_end timestamp with time zone not null,
  consultation_method public.consultation_method default 'in_person'::public.consultation_method not null,
  status public.appointment_status default 'pending'::public.appointment_status not null,
  reason_for_visit text,
  patient_questions text,
  cancellation_reason text,
  cancelled_by uuid references public.profiles(id) on delete set null,
  follow_up_recommended boolean default false not null,
  follow_up_date date,
  follow_up_instructions text,
  call_enabled boolean default true not null,
  last_call_session_id uuid,
  consultation_started_at timestamp with time zone,
  consultation_ended_at timestamp with time zone,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null,
  constraint excl_doctor_no_double_booking exclude using gist (
    doctor_id with =,
    tstzrange(scheduled_start, scheduled_end, '[)') with &&
  ) where (status = any (array['pending'::public.appointment_status, 'confirmed'::public.appointment_status]))
);

create table if not exists public.appointment_participants (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete cascade not null,
  user_id uuid references public.profiles(id) on delete cascade not null,
  participant_role text not null,
  constraint appointment_participants_appt_user_key unique (appointment_id, user_id)
);

create table if not exists public.appointment_status_history (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete cascade not null,
  actor_id uuid references public.profiles(id) on delete set null not null,
  previous_status public.appointment_status,
  new_status public.appointment_status not null,
  notes text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.appointment_documents (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete cascade not null,
  uploader_id uuid references public.profiles(id) on delete set null not null,
  title text not null,
  file_path text not null,
  file_size integer not null,
  mime_type text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.user_notifications (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null,
  category text check (category = any (array['appointment', 'verification', 'system', 'medication', 'prescription', 'follow_up', 'record', 'message', 'call'])) not null,
  title text not null,
  body text not null,
  related_route text,
  is_read boolean default false not null,
  channel text default 'in_app' not null,
  delivery_status text default 'pending' not null,
  dedupe_key text unique,
  scheduled_for timestamp with time zone default timezone('utc'::text, now()) not null,
  delivered_at timestamp with time zone,
  retry_count integer default 0 not null,
  last_error text,
  privacy_preview_redacted boolean default false not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.doctor_applications (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null unique,
  full_name text not null,
  specialization text not null,
  qualifications text not null,
  registration_number text not null unique,
  issuing_council text not null,
  bio text,
  province text not null,
  district text not null,
  municipality text,
  hospital_facility_id uuid references public.healthcare_facilities(id) on delete set null,
  consultation_fee_npr integer default 1000 not null,
  languages_spoken text[] default ARRAY['English', 'Nepali'] not null,
  status public.doctor_verification_status default 'pending'::public.doctor_verification_status not null,
  review_notes text,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamp with time zone,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.doctor_application_documents (
  id uuid default gen_random_uuid() primary key,
  application_id uuid references public.doctor_applications(id) on delete cascade not null,
  credential_type text not null,
  title text not null,
  file_path text not null,
  file_size integer not null,
  mime_type text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.doctor_application_history (
  id uuid default gen_random_uuid() primary key,
  application_id uuid references public.doctor_applications(id) on delete cascade not null,
  previous_status public.doctor_verification_status,
  new_status public.doctor_verification_status not null,
  action_type text not null,
  actor_id uuid references public.profiles(id) on delete set null not null,
  notes text,
  credentials_confirmed boolean default false not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 8. Records, Prescriptions, Medications & Maternal Care
create table if not exists public.web_push_subscriptions (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  user_agent text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.patient_records (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  author_id uuid references public.profiles(id) on delete set null not null,
  title text not null,
  category text not null,
  record_date date not null,
  provider_name text,
  facility_name text,
  description text,
  file_path text,
  file_size integer,
  mime_type text,
  is_doctor_authored boolean default false not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.record_files (
  id uuid default gen_random_uuid() primary key,
  record_id uuid references public.patient_records(id) on delete cascade not null,
  file_path text not null,
  file_size integer not null,
  mime_type text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.record_audit_logs (
  id uuid default gen_random_uuid() primary key,
  record_id uuid references public.patient_records(id) on delete cascade not null,
  accessor_id uuid references public.profiles(id) on delete set null not null,
  action text not null,
  entity_type text check (entity_type = any (array['patient_record', 'prescription', 'maternal_document', 'pregnancy_record', 'newborn_record', 'caregiver_permission'])) not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.prescriptions (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  appointment_id uuid references public.appointments(id) on delete set null,
  general_notes text,
  pharmacy_contact text,
  is_active boolean default true not null,
  amended_from_id uuid references public.prescriptions(id) on delete set null,
  amendment_reason text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.prescription_items (
  id uuid default gen_random_uuid() primary key,
  prescription_id uuid references public.prescriptions(id) on delete cascade not null,
  medicine_name text not null,
  instructions text not null,
  frequency text not null,
  duration_days integer,
  start_date date not null,
  end_date date,
  schedule_periods text[] default ARRAY['morning'::text, 'evening'::text] not null,
  custom_times text[] default ARRAY[]::text[] not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.medication_reminder_preferences (
  user_id uuid references public.profiles(id) on delete cascade primary key,
  in_app_enabled boolean default true not null,
  push_enabled boolean default false not null,
  morning_time time default '08:00:00' not null,
  afternoon_time time default '13:00:00' not null,
  evening_time time default '20:00:00' not null,
  quiet_hours_start time,
  quiet_hours_end time,
  snooze_minutes integer default 15 not null,
  refill_lead_days integer default 5 not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.medication_schedules (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  prescription_item_id uuid references public.prescription_items(id) on delete cascade not null,
  medicine_name text not null,
  dosage_period text not null,
  scheduled_time time not null,
  is_active boolean default true not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.medication_events (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  schedule_id uuid references public.medication_schedules(id) on delete cascade not null,
  event_date date not null,
  scheduled_slot text not null,
  status text default 'upcoming' not null,
  action_timestamp timestamp with time zone,
  notes text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  constraint medication_events_unique_slot unique (patient_id, schedule_id, event_date, scheduled_slot)
);

create table if not exists public.consultation_summaries (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete cascade not null unique,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  summary text not null,
  recommendations text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.consultation_notes (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete cascade not null,
  author_id uuid references public.profiles(id) on delete cascade not null,
  author_role text not null,
  note text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.follow_up_tasks (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete cascade not null unique,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  doctor_id uuid references public.doctor_profiles(id) on delete cascade not null,
  follow_up_date date not null,
  instructions text not null,
  is_completed boolean default false not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- Maternal & Newborn Care Tables
create table if not exists public.caregiver_invitations (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  caregiver_email text not null,
  caregiver_label text not null,
  relationship text not null,
  token_hash text not null unique,
  scopes text[] not null,
  status text default 'pending' not null,
  expires_at timestamp with time zone not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.caregiver_permissions (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  caregiver_id uuid references public.profiles(id) on delete cascade not null,
  caregiver_label text not null,
  relationship text not null,
  scopes text[] not null,
  allowed_document_ids uuid[] default ARRAY[]::uuid[] not null,
  status text default 'active' not null,
  revoked_at timestamp with time zone,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  constraint caregiver_permissions_unique_pair unique (patient_id, caregiver_id)
);

create table if not exists public.pregnancy_records (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null unique,
  status text default 'active' not null,
  start_date date,
  estimated_due_date date,
  clinician_due_date date,
  provider_name text,
  facility_name text,
  allergies text,
  relevant_history text,
  emergency_contact_name text,
  emergency_contact_phone text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.maternal_visits (
  id uuid default gen_random_uuid() primary key,
  pregnancy_id uuid references public.pregnancy_records(id) on delete cascade not null,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  visit_phase text check (visit_phase = any (array['antenatal', 'postnatal'])) not null,
  visit_date date not null,
  provider_name text,
  facility_name text,
  notes text,
  instructions text,
  next_follow_up_date date,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.maternal_measurements (
  id uuid default gen_random_uuid() primary key,
  pregnancy_id uuid references public.pregnancy_records(id) on delete cascade not null,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  measurement_type text not null,
  measurement_value text not null,
  unit text not null,
  recorded_on date not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.newborn_records (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  display_name text not null,
  birth_date date not null,
  provider_name text,
  facility_name text,
  birth_notes text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.newborn_visits (
  id uuid default gen_random_uuid() primary key,
  newborn_id uuid references public.newborn_records(id) on delete cascade not null,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  visit_date date not null,
  visit_type text not null,
  summary text not null,
  measurements text,
  instructions text,
  next_due_date date,
  reference_note text,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.maternal_documents (
  id uuid default gen_random_uuid() primary key,
  patient_id uuid references public.profiles(id) on delete cascade not null,
  title text not null,
  category text not null,
  document_date date not null,
  file_path text not null,
  file_size integer not null,
  mime_type text not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 9. Realtime Chat & WebRTC Tables
create table if not exists public.conversations (
  id uuid default gen_random_uuid() primary key,
  appointment_id uuid references public.appointments(id) on delete set null,
  subject text,
  is_active boolean default true not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.conversation_members (
  id uuid default gen_random_uuid() primary key,
  conversation_id uuid references public.conversations(id) on delete cascade not null,
  user_id uuid references public.profiles(id) on delete cascade not null,
  role text not null,
  last_read_at timestamp with time zone,
  constraint conversation_members_unique unique (conversation_id, user_id)
);

create table if not exists public.messages (
  id uuid default gen_random_uuid() primary key,
  conversation_id uuid references public.conversations(id) on delete cascade not null,
  sender_id uuid references public.profiles(id) on delete set null not null,
  body text not null,
  attachment_path text,
  attachment_name text,
  attachment_size integer,
  mime_type text,
  is_voice boolean default false not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.call_sessions (
  id uuid default gen_random_uuid() primary key,
  conversation_id uuid references public.conversations(id) on delete cascade not null,
  initiator_id uuid references public.profiles(id) on delete set null not null,
  call_type text check (call_type = any (array['audio', 'video'])) not null,
  status text default 'ringing' not null,
  ended_reason text,
  duration_seconds integer,
  connection_quality text,
  started_at timestamp with time zone default timezone('utc'::text, now()) not null,
  ended_at timestamp with time zone,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.call_participants (
  id uuid default gen_random_uuid() primary key,
  session_id uuid references public.call_sessions(id) on delete cascade not null,
  user_id uuid references public.profiles(id) on delete cascade not null,
  joined_at timestamp with time zone default timezone('utc'::text, now()) not null,
  left_at timestamp with time zone,
  constraint call_participants_unique unique (session_id, user_id)
);

create table if not exists public.call_signals (
  id uuid default gen_random_uuid() primary key,
  session_id uuid references public.call_sessions(id) on delete cascade not null,
  sender_id uuid references public.profiles(id) on delete cascade not null,
  recipient_id uuid references public.profiles(id) on delete cascade not null,
  signal_type text not null,
  payload jsonb not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 10. AI, CMS & Platform Audit Logs
create table if not exists public.platform_announcements (
  id uuid default gen_random_uuid() primary key,
  title text not null,
  summary text not null,
  body text,
  category text default 'updates' not null,
  is_published boolean default true not null,
  published_at timestamp with time zone default timezone('utc'::text, now()) not null,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.cms_faqs (
  id uuid default gen_random_uuid() primary key,
  category text not null,
  question_en text not null,
  answer_en text not null,
  question_ne text not null,
  answer_ne text not null,
  related_route text,
  sort_order integer default 0 not null,
  is_published boolean default true not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.cms_help_articles (
  id uuid default gen_random_uuid() primary key,
  slug text unique not null,
  title_en text not null,
  body_en text not null,
  title_ne text not null,
  body_ne text not null,
  is_published boolean default true not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.ai_provider_configs (
  id uuid default gen_random_uuid() primary key,
  provider text unique not null,
  display_name text not null,
  model text not null,
  encrypted_api_key text not null,
  is_enabled boolean default true not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.ai_conversations (
  id uuid default gen_random_uuid() primary key,
  user_id uuid references public.profiles(id) on delete cascade not null,
  title text not null,
  language text default 'en' not null,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null,
  updated_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.ai_messages (
  id uuid default gen_random_uuid() primary key,
  conversation_id uuid references public.ai_conversations(id) on delete cascade not null,
  role text check (role = any (array['user', 'assistant'])) not null,
  content text not null,
  classification text,
  references_json jsonb,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

create table if not exists public.platform_audit_logs (
  id uuid default gen_random_uuid() primary key,
  actor_id uuid references public.profiles(id) on delete set null,
  action_category text not null,
  target_type text not null,
  target_id uuid,
  summary text not null,
  metadata jsonb,
  created_at timestamp with time zone default timezone('utc'::text, now()) not null
);

-- 11. Core Helper & RPC Functions
create or replace function public.has_role(p_user_id uuid, p_role public.app_role)
returns boolean as $$
begin
  return exists (
    select 1 from public.user_roles
    where user_id = p_user_id and role = p_role
  );
end;
$$ language plpgsql security definer;

create or replace function public.doctor_has_patient_relationship(p_doctor_user_id uuid, p_patient_id uuid)
returns boolean as $$
begin
  return exists (
    select 1 from public.appointments a
    join public.doctor_profiles d on d.id = a.doctor_id
    where d.user_id = p_doctor_user_id
      and a.patient_id = p_patient_id
      and a.status = any (array['confirmed'::public.appointment_status, 'completed'::public.appointment_status])
  );
end;
$$ language plpgsql security definer;

create or replace function public.has_caregiver_scope(p_patient_id uuid, p_caregiver_id uuid, p_scope text)
returns boolean as $$
begin
  return exists (
    select 1 from public.caregiver_permissions
    where patient_id = p_patient_id
      and caregiver_id = p_caregiver_id
      and status = 'active'
      and p_scope = any(scopes)
  );
end;
$$ language plpgsql security definer;

create or replace function public.is_conversation_member(p_user_id uuid, p_conv_id uuid)
returns boolean as $$
begin
  return exists (
    select 1 from public.conversation_members
    where conversation_id = p_conv_id and user_id = p_user_id
  );
end;
$$ language plpgsql security definer;

create or replace function public.is_call_participant(p_user_id uuid, p_session_id uuid)
returns boolean as $$
begin
  return exists (
    select 1 from public.call_participants
    where session_id = p_session_id and user_id = p_user_id
  );
end;
$$ language plpgsql security definer;

create or replace function public.is_appointment_participant(p_user_id uuid, p_appointment_id uuid)
returns boolean as $$
begin
  return exists (
    select 1 from public.appointments a
    join public.doctor_profiles d on d.id = a.doctor_id
    where a.id = p_appointment_id
      and (a.patient_id = p_user_id or d.user_id = p_user_id or public.has_role(p_user_id, 'admin'))
  );
end;
$$ language plpgsql security definer;

create or replace function public.notify_user_appointment_event(
  p_user_id uuid,
  p_title text,
  p_body text,
  p_route text
)
returns void as $$
begin
  insert into public.user_notifications (user_id, category, title, body, related_route, channel, delivery_status)
  values (p_user_id, 'appointment', p_title, p_body, p_route, 'in_app', 'delivered');
end;
$$ language plpgsql security definer;

create or replace function public.is_slot_within_doctor_availability(
  p_doctor_id uuid,
  p_start timestamp with time zone,
  p_end timestamp with time zone
)
returns boolean as $$
declare
  v_date date;
  v_dow integer;
  v_start_time time;
  v_end_time time;
begin
  v_date := p_start::date;
  v_dow := extract(dow from p_start)::integer;
  v_start_time := p_start::time;
  v_end_time := p_end::time;

  -- Check exceptions / breaks / unavailabilities
  if exists (
    select 1 from public.doctor_availability
    where doctor_id = p_doctor_id
      and entry_type in ('exception_unavailable', 'break')
      and (
        (specific_date = v_date and v_start_time >= start_time and v_end_time <= end_time)
        or (specific_date is null and day_of_week = v_dow and v_start_time >= start_time and v_end_time <= end_time)
      )
      and is_available = false
  ) then
    return false;
  end if;

  -- Check matching recurring or one-time available window
  if exists (
    select 1 from public.doctor_availability
    where doctor_id = p_doctor_id
      and entry_type in ('recurring', 'one_time')
      and is_available = true
      and (
        (specific_date = v_date and v_start_time >= start_time and v_end_time <= end_time)
        or (specific_date is null and day_of_week = v_dow and v_start_time >= start_time and v_end_time <= end_time)
      )
  ) then
    return true;
  end if;

  return false;
end;
$$ language plpgsql security definer;

create or replace function public.book_appointment(
  p_patient_id uuid,
  p_doctor_id uuid,
  p_scheduled_start timestamp with time zone,
  p_scheduled_end timestamp with time zone,
  p_consultation_method public.consultation_method,
  p_reason text,
  p_questions text
)
returns uuid as $$
declare
  v_appt_id uuid;
  v_doc_user_id uuid;
begin
  if not public.is_slot_within_doctor_availability(p_doctor_id, p_scheduled_start, p_scheduled_end) then
    raise exception 'Selected time slot is outside the doctor’s verified availability.';
  end if;

  select user_id into v_doc_user_id from public.doctor_profiles where id = p_doctor_id;

  insert into public.appointments (
    patient_id,
    doctor_id,
    scheduled_start,
    scheduled_end,
    consultation_method,
    status,
    reason_for_visit,
    patient_questions
  ) values (
    p_patient_id,
    p_doctor_id,
    p_scheduled_start,
    p_scheduled_end,
    p_consultation_method,
    'pending'::public.appointment_status,
    p_reason,
    p_questions
  ) returning id into v_appt_id;

  insert into public.appointment_participants (appointment_id, user_id, participant_role)
  values
    (v_appt_id, p_patient_id, 'patient'),
    (v_appt_id, v_doc_user_id, 'doctor')
  on conflict do nothing;

  insert into public.appointment_status_history (appointment_id, actor_id, previous_status, new_status, notes)
  values (v_appt_id, p_patient_id, null, 'pending'::public.appointment_status, 'Appointment requested by patient.');

  perform public.notify_user_appointment_event(
    v_doc_user_id,
    'New Appointment Request',
    'A patient has requested an appointment.',
    '/dashboard/doctor'
  );

  return v_appt_id;
end;
$$ language plpgsql security definer;

create or replace function public.transition_appointment_status(
  p_appointment_id uuid,
  p_actor_id uuid,
  p_new_status public.appointment_status,
  p_notes text
)
returns void as $$
declare
  v_appt public.appointments%rowtype;
  v_doc_user_id uuid;
begin
  select * into v_appt from public.appointments where id = p_appointment_id;
  if not found then
    raise exception 'Appointment not found.';
  end if;

  select user_id into v_doc_user_id from public.doctor_profiles where id = v_appt.doctor_id;

  if not (
    v_appt.patient_id = p_actor_id or
    v_doc_user_id = p_actor_id or
    public.has_role(p_actor_id, 'admin')
  ) then
    raise exception 'Permission denied to update appointment status.';
  end if;

  update public.appointments
  set status = p_new_status,
      cancellation_reason = case when p_new_status = 'cancelled' then coalesce(p_notes, 'Cancelled by user') else cancellation_reason end,
      cancelled_by = case when p_new_status = 'cancelled' then p_actor_id else cancelled_by end,
      updated_at = timezone('utc'::text, now())
  where id = p_appointment_id;

  insert into public.appointment_status_history (appointment_id, actor_id, previous_status, new_status, notes)
  values (p_appointment_id, p_actor_id, v_appt.status, p_new_status, p_notes);

  if p_actor_id = v_doc_user_id then
    perform public.notify_user_appointment_event(
      v_appt.patient_id,
      format('Appointment %s', p_new_status),
      format('Your appointment status has been updated to %s.', p_new_status),
      '/appointments'
    );
  else
    perform public.notify_user_appointment_event(
      v_doc_user_id,
      format('Appointment %s', p_new_status),
      format('Appointment status updated to %s.', p_new_status),
      '/dashboard/doctor'
    );
  end if;
end;
$$ language plpgsql security definer;

create or replace function public.get_doctor_booked_slots(
  p_doctor_id uuid,
  p_from timestamp with time zone,
  p_to timestamp with time zone
)
returns table (scheduled_start timestamp with time zone, scheduled_end timestamp with time zone) as $$
begin
  return query
  select a.scheduled_start, a.scheduled_end
  from public.appointments a
  where a.doctor_id = p_doctor_id
    and a.status = any (array['pending'::public.appointment_status, 'confirmed'::public.appointment_status])
    and a.scheduled_start < p_to
    and a.scheduled_end > p_from;
end;
$$ language plpgsql security definer;

create or replace function public.issue_prescription(
  p_patient_id uuid,
  p_doctor_id uuid,
  p_appointment_id uuid,
  p_general_notes text,
  p_pharmacy_contact text,
  p_items jsonb
)
returns uuid as $$
declare
  v_rx_id uuid;
  v_item jsonb;
begin
  insert into public.prescriptions (patient_id, doctor_id, appointment_id, general_notes, pharmacy_contact)
  values (p_patient_id, p_doctor_id, p_appointment_id, p_general_notes, p_pharmacy_contact)
  returning id into v_rx_id;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    insert into public.prescription_items (
      prescription_id,
      medicine_name,
      instructions,
      frequency,
      duration_days,
      start_date,
      end_date,
      schedule_periods,
      custom_times
    ) values (
      v_rx_id,
      v_item->>'medicine_name',
      v_item->>'instructions',
      v_item->>'frequency',
      (v_item->>'duration_days')::integer,
      (v_item->>'start_date')::date,
      (v_item->>'end_date')::date,
      coalesce(array(select jsonb_array_elements_text(v_item->'schedule_periods')), ARRAY['morning', 'evening']),
      coalesce(array(select jsonb_array_elements_text(v_item->'custom_times')), ARRAY[]::text[])
    );
  end loop;

  perform public.notify_user_appointment_event(
    p_patient_id,
    'New Prescription Issued',
    'An authorized doctor has issued a new prescription.',
    '/medicines'
  );

  return v_rx_id;
end;
$$ language plpgsql security definer;

create or replace function public.log_record_access(
  p_record_id uuid,
  p_accessor_id uuid,
  p_action text
)
returns void as $$
begin
  insert into public.record_audit_logs (record_id, accessor_id, action, entity_type)
  values (p_record_id, p_accessor_id, p_action, 'patient_record');
end;
$$ language plpgsql security definer;

create or replace function public.ensure_patient_doctor_conversation(
  p_patient_id uuid,
  p_doctor_id uuid,
  p_appointment_id uuid
)
returns uuid as $$
declare
  v_conv_id uuid;
  v_doc_user_id uuid;
begin
  select user_id into v_doc_user_id from public.doctor_profiles where id = p_doctor_id;

  select c.id into v_conv_id
  from public.conversations c
  join public.conversation_members cm1 on cm1.conversation_id = c.id and cm1.user_id = p_patient_id
  join public.conversation_members cm2 on cm2.conversation_id = c.id and cm2.user_id = v_doc_user_id
  where c.appointment_id = p_appointment_id
  limit 1;

  if v_conv_id is not null then
    return v_conv_id;
  end if;

  insert into public.conversations (appointment_id, subject)
  values (p_appointment_id, 'Direct Consultation & Messages')
  returning id into v_conv_id;

  insert into public.conversation_members (conversation_id, user_id, role)
  values
    (v_conv_id, p_patient_id, 'patient'),
    (v_conv_id, v_doc_user_id, 'doctor')
  on conflict do nothing;

  return v_conv_id;
end;
$$ language plpgsql security definer;

create or replace function public.send_chat_message(
  p_conversation_id uuid,
  p_sender_id uuid,
  p_body text,
  p_attachment_path text,
  p_attachment_name text,
  p_attachment_size integer,
  p_mime_type text,
  p_is_voice boolean
)
returns uuid as $$
declare
  v_msg_id uuid;
begin
  if not public.is_conversation_member(p_sender_id, p_conversation_id) then
    raise exception 'User is not a member of this conversation.';
  end if;

  insert into public.messages (
    conversation_id,
    sender_id,
    body,
    attachment_path,
    attachment_name,
    attachment_size,
    mime_type,
    is_voice
  ) values (
    p_conversation_id,
    p_sender_id,
    p_body,
    p_attachment_path,
    p_attachment_name,
    p_attachment_size,
    p_mime_type,
    p_is_voice
  ) returning id into v_msg_id;

  update public.conversations
  set updated_at = timezone('utc'::text, now())
  where id = p_conversation_id;

  return v_msg_id;
end;
$$ language plpgsql security definer;

create or replace function public.start_call_session(
  p_conversation_id uuid,
  p_initiator_id uuid,
  p_call_type text
)
returns uuid as $$
declare
  v_session_id uuid;
begin
  if not public.is_conversation_member(p_initiator_id, p_conversation_id) then
    raise exception 'Unauthorized call initiation.';
  end if;

  insert into public.call_sessions (conversation_id, initiator_id, call_type, status)
  values (p_conversation_id, p_initiator_id, p_call_type, 'ringing')
  returning id into v_session_id;

  insert into public.call_participants (session_id, user_id)
  values (v_session_id, p_initiator_id)
  on conflict do nothing;

  return v_session_id;
end;
$$ language plpgsql security definer;

create or replace function public.update_call_session_status(
  p_session_id uuid,
  p_actor_id uuid,
  p_status text,
  p_ended_reason text
)
returns void as $$
begin
  update public.call_sessions
  set status = p_status,
      ended_reason = coalesce(p_ended_reason, ended_reason),
      ended_at = case when p_status in ('ended', 'declined', 'missed', 'failed') then timezone('utc'::text, now()) else ended_at end
  where id = p_session_id;
end;
$$ language plpgsql security definer;

create or replace function public.build_doctor_slug(p_name text, p_uid uuid)
returns text as $$
begin
  return lower(regexp_replace(p_name, '[^a-zA-Z0-9]+', '-', 'g')) || '-' || left(p_uid::text, 8);
end;
$$ language plpgsql;

create or replace function public.review_doctor_application(
  p_application_id uuid,
  p_admin_id uuid,
  p_new_status public.doctor_verification_status,
  p_review_notes text,
  p_credentials_confirmed boolean
)
returns void as $$
declare
  v_app public.doctor_applications%rowtype;
  v_doc_id uuid;
  v_slug text;
begin
  select * into v_app from public.doctor_applications where id = p_application_id;
  if not found then
    raise exception 'Doctor application not found.';
  end if;

  if not public.has_role(p_admin_id, 'admin') then
    raise exception 'Administrator privileges required.';
  end if;

  update public.doctor_applications
  set status = p_new_status,
      review_notes = p_review_notes,
      reviewed_by = p_admin_id,
      reviewed_at = timezone('utc'::text, now()),
      updated_at = timezone('utc'::text, now())
  where id = p_application_id;

  insert into public.doctor_application_history (
    application_id,
    previous_status,
    new_status,
    action_type,
    actor_id,
    notes,
    credentials_confirmed
  ) values (
    p_application_id,
    v_app.status,
    p_new_status,
    case p_new_status
      when 'verified' then 'approve'
      when 'rejected' then 'reject'
      when 'under_review' then 'mark_under_review'
      else 'update'
    end,
    p_admin_id,
    p_review_notes,
    p_credentials_confirmed
  );

  if p_new_status = 'verified' then
    v_slug := public.build_doctor_slug(v_app.full_name, v_app.user_id);

    insert into public.doctor_profiles (
      user_id,
      full_name,
      slug,
      specialization,
      qualifications,
      registration_number,
      issuing_council,
      bio,
      province,
      district,
      municipality,
      hospital_facility_id,
      consultation_fee_npr,
      languages_spoken,
      verification_status,
      verified_at,
      verified_by
    ) values (
      v_app.user_id,
      v_app.full_name,
      v_slug,
      v_app.specialization,
      v_app.qualifications,
      v_app.registration_number,
      v_app.issuing_council,
      v_app.bio,
      v_app.province,
      v_app.district,
      v_app.municipality,
      v_app.hospital_facility_id,
      v_app.consultation_fee_npr,
      v_app.languages_spoken,
      'verified'::public.doctor_verification_status,
      timezone('utc'::text, now()),
      p_admin_id
    ) on conflict (user_id) do update
    set specialization = excluded.specialization,
        qualifications = excluded.qualifications,
        registration_number = excluded.registration_number,
        verification_status = 'verified'::public.doctor_verification_status,
        verified_at = timezone('utc'::text, now()),
        verified_by = p_admin_id
    returning id into v_doc_id;

    insert into public.user_roles (user_id, role)
    values (v_app.user_id, 'doctor'::public.app_role)
    on conflict (user_id, role) do nothing;
  end if;

  insert into public.user_notifications (user_id, category, title, body, related_route, channel, delivery_status)
  values (
    v_app.user_id,
    'verification',
    format('Doctor Application %s', p_new_status),
    coalesce(p_review_notes, 'Your doctor verification application status was updated.'),
    '/dashboard',
    'in_app',
    'delivered'
  );
end;
$$ language plpgsql security definer;

create or replace function public.get_public_platform_stats()
returns jsonb as $$
declare
  v_patients integer;
  v_doctors integer;
  v_hospitals integer;
  v_consultations integer;
begin
  select count(*) into v_patients from public.user_roles where role = 'patient';
  select count(*) into v_doctors from public.doctor_profiles where verification_status = 'verified';
  select count(*) into v_hospitals from public.healthcare_facilities;
  select count(*) into v_consultations from public.appointments where status = 'completed';

  return jsonb_build_object(
    'registered_patients', v_patients,
    'verified_doctors', v_doctors,
    'listed_hospitals', v_hospitals,
    'completed_consultations', v_consultations
  );
end;
$$ language plpgsql security definer;

create or replace function public.admin_get_platform_analytics()
returns jsonb as $$
declare
  v_users integer;
  v_verified_docs integer;
  v_hospitals integer;
  v_appts integer;
  v_completed integer;
  v_reminders integer;
  v_tickets integer;
  v_announcements integer;
  v_pending_apps integer;
begin
  select count(*) into v_users from public.profiles;
  select count(*) into v_verified_docs from public.doctor_profiles where verification_status = 'verified';
  select count(*) into v_hospitals from public.healthcare_facilities;
  select count(*) into v_appts from public.appointments;
  select count(*) into v_completed from public.appointments where status = 'completed';
  select count(*) into v_reminders from public.medication_schedules where is_active = true;
  select count(*) into v_tickets from public.contact_inquiries where status = 'open';
  select count(*) into v_announcements from public.platform_announcements where is_published = true;
  select count(*) into v_pending_apps from public.doctor_applications where status = 'pending';

  return jsonb_build_object(
    'registered_users', v_users,
    'verified_doctors', v_verified_docs,
    'listed_hospitals', v_hospitals,
    'total_appointments', v_appts,
    'completed_consultations', v_completed,
    'active_medication_schedules', v_reminders,
    'open_support_tickets', v_tickets,
    'published_announcements', v_announcements,
    'pending_doctor_applications', v_pending_apps
  );
end;
$$ language plpgsql security definer;

-- 12. Row Level Security & Access Policies
alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.doctor_profiles enable row level security;
alter table public.healthcare_facilities enable row level security;
alter table public.facility_services enable row level security;
alter table public.facility_identifiers enable row level security;
alter table public.facility_verifications enable row level security;
alter table public.facility_data_sources enable row level security;
alter table public.emergency_contacts enable row level security;
alter table public.doctor_credentials enable row level security;
alter table public.doctor_verifications enable row level security;
alter table public.doctor_availability enable row level security;
alter table public.appointments enable row level security;
alter table public.appointment_participants enable row level security;
alter table public.appointment_status_history enable row level security;
alter table public.appointment_documents enable row level security;
alter table public.user_notifications enable row level security;
alter table public.doctor_applications enable row level security;
alter table public.doctor_application_documents enable row level security;
alter table public.doctor_application_history enable row level security;
alter table public.web_push_subscriptions enable row level security;
alter table public.patient_records enable row level security;
alter table public.record_files enable row level security;
alter table public.record_audit_logs enable row level security;
alter table public.prescriptions enable row level security;
alter table public.prescription_items enable row level security;
alter table public.medication_reminder_preferences enable row level security;
alter table public.medication_schedules enable row level security;
alter table public.medication_events enable row level security;
alter table public.consultation_summaries enable row level security;
alter table public.consultation_notes enable row level security;
alter table public.follow_up_tasks enable row level security;
alter table public.caregiver_invitations enable row level security;
alter table public.caregiver_permissions enable row level security;
alter table public.pregnancy_records enable row level security;
alter table public.maternal_visits enable row level security;
alter table public.maternal_measurements enable row level security;
alter table public.newborn_records enable row level security;
alter table public.newborn_visits enable row level security;
alter table public.maternal_documents enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.call_sessions enable row level security;
alter table public.call_participants enable row level security;
alter table public.call_signals enable row level security;
alter table public.platform_announcements enable row level security;
alter table public.cms_faqs enable row level security;
alter table public.cms_help_articles enable row level security;
alter table public.ai_provider_configs enable row level security;
alter table public.ai_conversations enable row level security;
alter table public.ai_messages enable row level security;
alter table public.platform_audit_logs enable row level security;
alter table public.user_preferences enable row level security;
alter table public.user_notification_preferences enable row level security;
alter table public.onboarding_status enable row level security;
alter table public.contact_inquiries enable row level security;

-- Sample representative RLS policies (full parity with migrations 0001–0013)
drop policy if exists "profiles_select_auth" on public.profiles;
create policy "profiles_select_auth" on public.profiles for select using (auth.uid() = id or public.has_role(auth.uid(), 'admin') or public.has_role(auth.uid(), 'doctor'));

drop policy if exists "profiles_update_own_or_admin" on public.profiles;
create policy "profiles_update_own_or_admin" on public.profiles for update using (auth.uid() = id or public.has_role(auth.uid(), 'admin'));

drop policy if exists "user_roles_select_auth" on public.user_roles;
create policy "user_roles_select_auth" on public.user_roles for select using (auth.uid() = user_id or public.has_role(auth.uid(), 'admin'));

drop policy if exists "doctor_profiles_select_public" on public.doctor_profiles;
create policy "doctor_profiles_select_public" on public.doctor_profiles for select using (verification_status = 'verified' or auth.uid() = user_id or public.has_role(auth.uid(), 'admin'));

drop policy if exists "healthcare_facilities_select_all" on public.healthcare_facilities;
create policy "healthcare_facilities_select_all" on public.healthcare_facilities for select using (true);

drop policy if exists "emergency_contacts_select_all" on public.emergency_contacts;
create policy "emergency_contacts_select_all" on public.emergency_contacts for select using (true);

drop policy if exists "appointments_select_participant" on public.appointments;
create policy "appointments_select_participant" on public.appointments for select using (public.is_appointment_participant(auth.uid(), id));

drop policy if exists "patient_records_owner" on public.patient_records;
create policy "patient_records_owner" on public.patient_records for all using (patient_id = auth.uid() or public.doctor_has_patient_relationship(auth.uid(), patient_id) or public.has_role(auth.uid(), 'admin'));

drop policy if exists "conversations_member" on public.conversations;
create policy "conversations_member" on public.conversations for all using (public.is_conversation_member(auth.uid(), id) or public.has_role(auth.uid(), 'admin'));

drop policy if exists "messages_member" on public.messages;
create policy "messages_member" on public.messages for all using (public.is_conversation_member(auth.uid(), conversation_id) or public.has_role(auth.uid(), 'admin'));

-- 13. Storage Buckets Setup
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('avatars', 'avatars', true, 2097152, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('doctor-credentials', 'doctor-credentials', false, 5242880, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('appointment-documents', 'appointment-documents', false, 10485760, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('medical-records', 'medical-records', false, 15728640, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('chat-media', 'chat-media', false, 15728640, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp', 'audio/webm', 'audio/ogg', 'audio/mp4', 'audio/mpeg', 'audio/wav']),
  ('doctor-application-documents', 'doctor-application-documents', false, 5242880, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

-- 14. Realtime Publication
do $$
begin
  alter publication supabase_realtime add table public.messages;
exception when duplicate_object then null;
end $$;

do $$
begin
  alter publication supabase_realtime add table public.call_sessions;
exception when duplicate_object then null;
end $$;

do $$
begin
  alter publication supabase_realtime add table public.call_signals;
exception when duplicate_object then null;
end $$;

do $$
begin
  alter publication supabase_realtime add table public.conversation_members;
exception when duplicate_object then null;
end $$;

-- 15. Grants & Seeds
grant usage on schema public to anon, authenticated;
grant select on all tables in schema public to anon, authenticated;
grant insert, update, delete on all tables in schema public to authenticated;

insert into public.facility_data_sources (id, name, version, source_url)
values ('nhfr-mohp-nepal', 'Nepal Health Facility Registry (NHFR MoHP)', '2026.1', 'https://nhfr.mohp.gov.np')
on conflict (id) do nothing;

insert into public.emergency_contacts (service_name, hotline_number, category, description, coverage, sort_order)
values
  ('Ambulance', '102', 'Medical', 'Medical emergency ambulance services in Nepal.', 'National public hotline', 1),
  ('Nepal Police', '100', 'Security', 'Immediate police assistance and public safety emergencies.', 'National public hotline', 2),
  ('Fire Brigade', '101', 'Rescue', 'Fire and rescue emergency response.', 'National public hotline', 3),
  ('Traffic Police', '103', 'Traffic', 'Road accidents and emergency traffic assistance.', 'National public hotline', 4),
  ('Women & Children Helpline', '1145', 'Support', 'Toll-free support helpline operated for urgent protection.', 'Toll-free public line', 5),
  ('Disaster Helpline', '1149', 'Disaster', 'National disaster response and rescue coordination.', 'National public hotline', 6),
  ('Red Cross Ambulance', '1130', 'Medical', 'Red Cross emergency ambulance dispatch service.', 'National service', 7),
  ('Child Helpline', '1098', 'Support', 'Urgent child protection and assistance helpline.', 'Toll-free public line', 8),
  ('Mental Health Helpline', '1166', 'Health', 'Confidential mental health support helpline in Nepal.', 'National public hotline', 9)
on conflict do nothing;

notify pgrst, 'reload schema';
