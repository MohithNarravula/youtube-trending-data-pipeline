const baseUrl = (import.meta.env.VITE_API_BASE_URL || window.__DASHBOARD_CONFIG__?.apiUrl || '').replace(/\/$/, '');

export async function getDashboard(days) {
  if (!baseUrl) throw new Error('Dashboard API is not configured. Set VITE_API_BASE_URL or deploy with Terraform.');
  const result = await fetch(`${baseUrl}/dashboard?days=${days}`);
  const body = await result.json();
  if (!result.ok) throw new Error(body.detail || body.message || 'The analytics service could not be reached.');
  return body;
}
