import type { NodeHttpRequest, NodeHttpResponse } from '../../server/httpUtils.ts';
import { handleAdminDoctorApplicationsRequest } from '../../server/doctorApplicationsService.ts';

export default async function handler(req: NodeHttpRequest, res: NodeHttpResponse): Promise<void> {
  await handleAdminDoctorApplicationsRequest(req, res);
}
