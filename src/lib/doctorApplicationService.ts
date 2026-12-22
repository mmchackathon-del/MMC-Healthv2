import { isSupabaseConfigured, supabase } from './supabase';
import type { ServiceResult } from './authService';
import type {
  DoctorApplicationDocumentRecord,
  DoctorApplicationDocumentType,
  DoctorApplicationHistoryRecord,
  DoctorApplicationRecord,
  DoctorApplicationStatus,
} from '../types/database';
import {
  buildApplicationDocStoragePath,
  validateApplicationDocumentFile,
  type AdminReviewAction,
  type DoctorApplicationFormInput,
} from '../utils/doctorApplicationUtils';
import { sanitizePlainText, sanitizeSingleLine } from '../utils/validation';

const DOC_BUCKET = 'doctor-application-documents';

async function getBearerHeaders(): Promise<Record<string, string>> {
  if (!isSupabaseConfigured || !supabase) return {};
  const { data } = await supabase.auth.getSession();
  const token = data.session?.access_token;
  return token ? { Authorization: `Bearer ${token}` } : {};
}

// =========================================================================
// Applicant (Patient) Self-Service Operations
// =========================================================================

export async function fetchMyDoctorApplications(userId: string): Promise<
  ServiceResult<{
    applications: DoctorApplicationRecord[];
    documentsByApp: Record<string, DoctorApplicationDocumentRecord[]>;
    historyByApp: Record<string, DoctorApplicationHistoryRecord[]>;
  }>
> {
  if (!isSupabaseConfigured || !supabase) {
    return {
      ok: false,
      code: 'not_configured',
      data: { applications: [], documentsByApp: {}, historyByApp: {} },
    };
  }

  const appsRes = await supabase
    .from('doctor_applications')
    .select('*')
    .eq('applicant_user_id', userId)
    .order('submitted_at', { ascending: false });

  if (appsRes.error) {
    return {
      ok: false,
      code: 'network',
      error: appsRes.error.message,
      data: { applications: [], documentsByApp: {}, historyByApp: {} },
    };
  }

  const applications = (appsRes.data ?? []) as DoctorApplicationRecord[];
  if (applications.length === 0) {
    return { ok: true, data: { applications: [], documentsByApp: {}, historyByApp: {} } };
  }

  const appIds = applications.map((a) => a.id);
  const [docsRes, historyRes] = await Promise.all([
    supabase
      .from('doctor_application_documents')
      .select('*')
      .in('application_id', appIds)
      .order('created_at', { ascending: false }),
    supabase
      .from('doctor_application_history')
      .select('*')
      .in('application_id', appIds)
      .order('created_at', { ascending: false }),
  ]);

  const documentsByApp: Record<string, DoctorApplicationDocumentRecord[]> = {};
  for (const doc of (docsRes.data ?? []) as DoctorApplicationDocumentRecord[]) {
    if (!documentsByApp[doc.application_id]) documentsByApp[doc.application_id] = [];
    documentsByApp[doc.application_id].push(doc);
  }

  const historyByApp: Record<string, DoctorApplicationHistoryRecord[]> = {};
  for (const h of (historyRes.data ?? []) as DoctorApplicationHistoryRecord[]) {
    if (!historyByApp[h.application_id]) historyByApp[h.application_id] = [];
    historyByApp[h.application_id].push(h);
  }

  return { ok: true, data: { applications, documentsByApp, historyByApp } };
}

export async function submitDoctorApplication(params: {
  applicantUserId: string;
  email: string;
  form: DoctorApplicationFormInput;
  documents: Array<{ file: File; documentType: DoctorApplicationDocumentType }>;
}): Promise<ServiceResult<DoctorApplicationRecord | null>> {
  if (!isSupabaseConfigured || !supabase) {
    return { ok: false, code: 'not_configured', error: 'Supabase is not configured.' };
  }

  // Validate all documents before inserting application row
  for (const item of params.documents) {
    const check = validateApplicationDocumentFile({
      name: item.file.name,
      type: item.file.type,
      size: item.file.size,
    });
    if (!check.valid) {
      return { ok: false, code: 'validation', error: check.error };
    }
  }

  const years = Number(String(params.form.experienceYears).trim());

  const { data: created, error } = await supabase
    .from('doctor_applications')
    .insert({
      applicant_user_id: params.applicantUserId,
      full_name: sanitizeSingleLine(params.form.fullName),
      email: sanitizeSingleLine(params.email).toLowerCase(),
      phone: sanitizeSingleLine(params.form.phone),
      specialization: sanitizeSingleLine(params.form.specialization),
      registration_number: sanitizeSingleLine(params.form.registrationNumber),
      qualification: sanitizeSingleLine(params.form.qualification),
      medical_institution: sanitizeSingleLine(params.form.medicalInstitution),
      experience_years: Number.isFinite(years) ? Math.max(0, Math.min(70, Math.floor(years))) : 0,
      experience_summary: sanitizePlainText(params.form.experienceSummary) || null,
      status: 'pending',
    })
    .select('*')
    .single();

  if (error || !created) {
    const msg = error?.message ?? 'Unable to submit application.';
    if (msg.toLowerCase().includes('idx_doctor_applications_one_active') || msg.toLowerCase().includes('duplicate')) {
      return {
        ok: false,
        code: 'validation',
        error: 'You already have an active doctor application under review.',
      };
    }
    return { ok: false, code: 'network', error: msg };
  }

  const application = created as DoctorApplicationRecord;

  // Record submission in immutable history
  await supabase.from('doctor_application_history').insert({
    application_id: application.id,
    previous_status: null,
    new_status: 'pending',
    action_type: 'submitted',
    actor_id: params.applicantUserId,
    notes: 'Doctor verification application submitted.',
    credentials_confirmed: false,
  });

  // Upload supporting documents to private bucket under applicant's folder
  for (const item of params.documents) {
    const check = validateApplicationDocumentFile({
      name: item.file.name,
      type: item.file.type,
      size: item.file.size,
    });
    if (!check.valid || !check.extension || !check.safeFileName) continue;

    const docId = crypto.randomUUID();
    const storagePath = buildApplicationDocStoragePath(
      params.applicantUserId,
      application.id,
      docId,
      check.extension
    );

    const uploadRes = await supabase.storage
      .from(DOC_BUCKET)
      .upload(storagePath, item.file, {
        contentType: item.file.type,
        upsert: false,
      });

    if (uploadRes.error) {
      return {
        ok: false,
        code: 'network',
        error: `Application saved, but uploading "${check.safeFileName}" failed: ${uploadRes.error.message}`,
        data: application,
      };
    }

    await supabase.from('doctor_application_documents').insert({
      id: docId,
      application_id: application.id,
      applicant_user_id: params.applicantUserId,
      document_type: item.documentType,
      file_name: check.safeFileName,
      storage_path: storagePath,
      mime_type: item.file.type,
      file_size_bytes: item.file.size,
    });
  }

  return { ok: true, data: application };
}

export async function resubmitMoreInfoDoctorApplication(params: {
  applicantUserId: string;
  applicationId: string;
  note?: string;
  documents: Array<{ file: File; documentType: DoctorApplicationDocumentType }>;
}): Promise<ServiceResult<null>> {
  if (!isSupabaseConfigured || !supabase) {
    return { ok: false, code: 'not_configured', error: 'Supabase is not configured.' };
  }

  for (const item of params.documents) {
    const check = validateApplicationDocumentFile({
      name: item.file.name,
      type: item.file.type,
      size: item.file.size,
    });
    if (!check.valid) {
      return { ok: false, code: 'validation', error: check.error };
    }
  }

  for (const item of params.documents) {
    const check = validateApplicationDocumentFile({
      name: item.file.name,
      type: item.file.type,
      size: item.file.size,
    });
    if (!check.valid || !check.extension || !check.safeFileName) continue;

    const docId = crypto.randomUUID();
    const storagePath = buildApplicationDocStoragePath(
      params.applicantUserId,
      params.applicationId,
      docId,
      check.extension
    );

    const uploadRes = await supabase.storage
      .from(DOC_BUCKET)
      .upload(storagePath, item.file, { contentType: item.file.type, upsert: false });

    if (uploadRes.error) {
      return { ok: false, code: 'network', error: uploadRes.error.message };
    }

    await supabase.from('doctor_application_documents').insert({
      id: docId,
      application_id: params.applicationId,
      applicant_user_id: params.applicantUserId,
      document_type: item.documentType,
      file_name: check.safeFileName,
      storage_path: storagePath,
      mime_type: item.file.type,
      file_size_bytes: item.file.size,
    });
  }

  const updateRes = await supabase
    .from('doctor_applications')
    .update({
      status: 'pending',
      experience_summary: params.note ? sanitizePlainText(params.note).slice(0, 2000) : undefined,
    })
    .eq('id', params.applicationId)
    .eq('applicant_user_id', params.applicantUserId);

  if (updateRes.error) {
    return { ok: false, code: 'network', error: updateRes.error.message };
  }

  await supabase.from('doctor_application_history').insert({
    application_id: params.applicationId,
    previous_status: 'more_info_required',
    new_status: 'pending',
    action_type: 'resubmitted',
    actor_id: params.applicantUserId,
    notes: sanitizePlainText(params.note ?? '') || 'Applicant uploaded requested information.',
    credentials_confirmed: false,
  });

  return { ok: true, data: null };
}

export async function createApplicantSignedDocUrl(storagePath: string): Promise<ServiceResult<string | null>> {
  if (!isSupabaseConfigured || !supabase) {
    return { ok: false, code: 'not_configured', data: null };
  }
  const { data, error } = await supabase.storage
    .from(DOC_BUCKET)
    .createSignedUrl(storagePath, 120);
  if (error || !data?.signedUrl) {
    return { ok: false, code: 'network', error: error?.message ?? 'Unable to open document.', data: null };
  }
  return { ok: true, data: data.signedUrl };
}

// =========================================================================
// Protected Admin Operations (/api/admin/doctor-applications)
// =========================================================================

export async function fetchAdminDoctorApplications(params: {
  status?: '' | DoctorApplicationStatus;
  page?: number;
  pageSize?: number;
}): Promise<ServiceResult<{ items: DoctorApplicationRecord[]; total: number; page: number; pageSize: number }>> {
  const auth = await getBearerHeaders();
  if (!auth.Authorization) {
    return { ok: false, code: 'unauthorized', error: 'Administrator session required.' };
  }
  const qs = new URLSearchParams();
  if (params.status) qs.set('status', params.status);
  qs.set('page', String(params.page ?? 1));
  qs.set('pageSize', String(params.pageSize ?? 12));

  try {
    const res = await fetch(`/api/admin/doctor-applications?${qs.toString()}`, { headers: auth });
    const data = (await res.json()) as {
      items?: DoctorApplicationRecord[];
      total?: number;
      page?: number;
      pageSize?: number;
      error?: string;
    };
    if (!res.ok) {
      return {
        ok: false,
        code: res.status === 401 || res.status === 403 ? 'unauthorized' : 'network',
        error: data.error || 'Unable to load doctor applications.',
      };
    }
    return {
      ok: true,
      data: {
        items: data.items ?? [],
        total: data.total ?? 0,
        page: data.page ?? 1,
        pageSize: data.pageSize ?? 12,
      },
    };
  } catch {
    return { ok: false, code: 'network', error: 'Network error loading doctor applications.' };
  }
}

export async function fetchAdminDoctorApplicationDetail(applicationId: string): Promise<
  ServiceResult<{
    application: DoctorApplicationRecord;
    documents: DoctorApplicationDocumentRecord[];
    history: DoctorApplicationHistoryRecord[];
  }>
> {
  const auth = await getBearerHeaders();
  if (!auth.Authorization) {
    return { ok: false, code: 'unauthorized', error: 'Administrator session required.' };
  }
  try {
    const res = await fetch(
      `/api/admin/doctor-applications?id=${encodeURIComponent(applicationId)}`,
      { headers: auth }
    );
    const data = (await res.json()) as {
      application?: DoctorApplicationRecord;
      documents?: DoctorApplicationDocumentRecord[];
      history?: DoctorApplicationHistoryRecord[];
      error?: string;
    };
    if (!res.ok || !data.application) {
      return {
        ok: false,
        code: res.status === 401 || res.status === 403 ? 'unauthorized' : 'network',
        error: data.error || 'Unable to load application details.',
      };
    }
    return {
      ok: true,
      data: {
        application: data.application,
        documents: data.documents ?? [],
        history: data.history ?? [],
      },
    };
  } catch {
    return { ok: false, code: 'network', error: 'Network error loading application details.' };
  }
}

export async function reviewDoctorApplicationViaApi(params: {
  applicationId: string;
  action: AdminReviewAction;
  notes?: string;
  rejectionReason?: string;
  credentialsConfirmed?: boolean;
}): Promise<ServiceResult<{ application: DoctorApplicationRecord; roleGranted: boolean }>> {
  const auth = await getBearerHeaders();
  if (!auth.Authorization) {
    return { ok: false, code: 'unauthorized', error: 'Administrator session required.' };
  }
  try {
    const res = await fetch('/api/admin/doctor-applications', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', ...auth },
      body: JSON.stringify(params),
    });
    const data = (await res.json()) as {
      ok?: boolean;
      application?: DoctorApplicationRecord;
      roleGranted?: boolean;
      error?: string;
    };
    if (!res.ok || !data.ok || !data.application) {
      return {
        ok: false,
        code: res.status === 401 || res.status === 403 ? 'unauthorized' : 'network',
        error: data.error || 'Unable to save review decision.',
      };
    }
    return {
      ok: true,
      data: {
        application: data.application,
        roleGranted: Boolean(data.roleGranted),
      },
    };
  } catch {
    return { ok: false, code: 'network', error: 'Network error saving review decision.' };
  }
}

export async function fetchAdminVerificationHistory(params: {
  page?: number;
  pageSize?: number;
}): Promise<
  ServiceResult<{
    items: DoctorApplicationHistoryRecord[];
    total: number;
    page: number;
    pageSize: number;
  }>
> {
  const auth = await getBearerHeaders();
  if (!auth.Authorization) {
    return { ok: false, code: 'unauthorized', error: 'Administrator session required.' };
  }
  const qs = new URLSearchParams({
    view: 'history',
    page: String(params.page ?? 1),
    pageSize: String(params.pageSize ?? 20),
  });
  try {
    const res = await fetch(`/api/admin/doctor-applications?${qs.toString()}`, { headers: auth });
    const data = (await res.json()) as {
      items?: DoctorApplicationHistoryRecord[];
      total?: number;
      page?: number;
      pageSize?: number;
      error?: string;
    };
    if (!res.ok) {
      return {
        ok: false,
        code: res.status === 401 || res.status === 403 ? 'unauthorized' : 'network',
        error: data.error || 'Unable to load verification history.',
      };
    }
    return {
      ok: true,
      data: {
        items: data.items ?? [],
        total: data.total ?? 0,
        page: data.page ?? 1,
        pageSize: data.pageSize ?? 20,
      },
    };
  } catch {
    return { ok: false, code: 'network', error: 'Network error loading verification history.' };
  }
}
