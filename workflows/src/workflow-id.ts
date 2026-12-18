/** One report maps to one workflow, so submitting it twice cannot start a second run. */
export function workflowIdFor(reportId: string): string {
  if (!reportId.trim()) throw new Error('reportId is required');
  return `referral-${reportId}`;
}
