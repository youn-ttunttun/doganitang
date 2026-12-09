export const guestIntakeOrigin = import.meta.env.VITE_GUEST_INTAKE_ORIGIN?.trim()

export type Availability = { day: number; start: string; end: string }
export type PhoneChallenge = { challengeId: string; proof: string; developmentCode?: string }
export type GuestReceipt = { applicationId: string; inviteExpiresAt: string; developmentInvite?: { url: string; code: string } }

export async function guestIntake<T>(path: 'start' | 'verify' | 'submit', body: object): Promise<T> {
  if (!guestIntakeOrigin) throw new Error('휴대폰 인증 연결을 준비하고 있어요.')
  const response = await fetch(new URL(`/api/guest-intake/${path}`, guestIntakeOrigin), {
    method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body),
    credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(12000),
  })
  const result = await response.json()
  if (!response.ok) throw new Error(typeof result.error === 'string' ? result.error : '잠시 뒤 다시 시도해 주세요.')
  return result as T
}
