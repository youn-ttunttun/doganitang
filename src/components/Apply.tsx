import { useEffect, useRef, useState } from 'react'
import { useSearchParams } from 'react-router-dom'
import { Check, Copy, Instagram, Loader2, Send } from 'lucide-react'
import { useContent } from '../lib/siteContent'
import { trialLesson } from '../trialLesson'
import {
  buildDmText,
  isBackendReady,
  submitApplication,
  type ApplicationInput,
} from '../lib/applications'
import Section from './Section'
import { AvailabilityGrid, StepPanel, StyleQuestions, focusStep, invalidStep, readAnswers } from './intake/fields'
import { days, readStudentProfile, selectedWindows } from '../lib/intake-profile'
import './intake/intake.css'
import { guestIntake, guestIntakeOrigin, type GuestReceipt, type PhoneChallenge } from '../lib/guest-intake'

const GRADES = ['고1', '고2', '고3', 'N수', '중등', '자퇴', '기타: 직장인, 만학도 등']
const COURSES = ['Pre (기초부터)', '대수', '미적분1', '확률과 통계', '아직 모르겠어요']
const BIRTH_YEARS = Array.from({ length: new Date().getFullYear() - 1950 + 1 }, (_, index) => 1950 + index)

/** 어디서 보고 왔는지. 홍보를 어디에 더 쓸지 정하는 근거가 됩니다. */
const SOURCES = [
  { value: '인스타그램', label: '인스타그램' },
  { value: '지인 소개', label: '지인 소개' },
  { value: '검색(네이버·구글)', label: '검색 (네이버, 구글)' },
  { value: '학교·학원', label: '학교 또는 학원' },
  { value: '기타', label: '기타' },
]

const RECENT_GRADES = [
  '3등급', '4등급', '5등급',
  '6등급', '7등급', '8등급', '9등급', '아직 본 적 없어요',
]

const EMPTY: ApplicationInput = {
  kind: 'trial',
  name: '',
  contact: '',
  guardianContact: '',
  grade: '',
  course: '',
  level: '',
  message: '',
  source: '',
  recentGrade: '',
  plan: '',
  birthYear: '',
  gender: '',
  recentExam: '',
  tuitionConfirmed: false,
  paymentTermsAgreed: false,
  marketingSms: false, marketingEmail: false, marketingPhone: '', marketingEmailAddress: '',
}

type Status = 'idle' | 'sending' | 'done' | 'error'

export default function Apply() {
  const { apply: applyCopy, site, pricing } = useContent()
  const [form, setForm] = useState<ApplicationInput>(EMPTY)
  const [params] = useSearchParams()

  // 수강료 카드에서 넘어오면 주소에 고른 수업이 붙어 옵니다. (/apply?plan=주 2회)
  useEffect(() => {
    const picked = params.get('plan')
    if (picked) setForm((prev) => ({ ...prev, plan: picked }))
  }, [params])

  // 진단 테스트를 풀고 넘어온 경우, 결과를 '현재 수학 상황'에 자동으로 채웁니다.
  useEffect(() => {
    try {
      const saved = sessionStorage.getItem('teamlesson:diagnostic')
      if (saved) setForm((prev) => ({ ...prev, level: saved }))
    } catch {
      // 저장소 접근이 막혀 있으면 그냥 빈 폼으로 둡니다.
    }
  }, [])
  const [agreed, setAgreed] = useState(false)
  const [ageConfirmed, setAgeConfirmed] = useState(false)
  const [status, setStatus] = useState<Status>('idle')
  const [copied, setCopied] = useState(false)
  const [step, setStep] = useState(0)
  const [cells, setCells] = useState<Set<number>>(() => new Set())
  const [allowsLate, setAllowsLate] = useState(false)
  const [preferredDays, setPreferredDays] = useState<number[]>([])
  const titles = ['기본 정보', '수학 학습 정보', '연락처 확인', '정규 수업이 가능한 요일과 시간', '원하는 수업 방식', '확인하고 제출']
  const [challenge, setChallenge] = useState<PhoneChallenge>()
  const [phoneCode, setPhoneCode] = useState('')
  const [phoneVerified, setPhoneVerified] = useState(false)
  const [phoneBusy, setPhoneBusy] = useState(false)
  const [phoneMessage, setPhoneMessage] = useState('')
  const [receipt, setReceipt] = useState<GuestReceipt>()
  const [submitError, setSubmitError] = useState('')
  const operation = useRef<string>()
  const busy = useRef(false)

  const set = <K extends keyof ApplicationInput>(key: K, value: ApplicationInput[K]) =>
    setForm((prev) => ({ ...prev, [key]: value }))

  const filled = form.name.trim() && form.contact.trim() && form.grade && form.course && form.birthYear && form.level.trim() && form.source && (!GRADES.slice(0, 3).concat('중등').includes(form.grade) || form.guardianContact.trim())
  const availability = selectedWindows(cells)
  const canSubmit = Boolean(filled) && (!form.marketingSms || /^01[016789][0-9]{7,8}$/.test(form.marketingPhone.replace(/[- ]/g, ''))) && (!form.marketingEmail || /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(form.marketingEmailAddress)) && agreed && form.tuitionConfirmed && form.paymentTermsAgreed && (Number(form.birthYear) < 2012 || (Number(form.birthYear) === 2012 && ageConfirmed)) && status !== 'sending' && availability.length > 0 && (!guestIntakeOrigin || (phoneVerified && !phoneBusy))

  function resetVerification() {
    setChallenge(undefined)
    setPhoneVerified(false)
    setPhoneCode('')
    setPhoneMessage('')
  }

  function move(target: number, element: HTMLFormElement, showInvalid = false) {
    setStep(target)
    focusStep(element, showInvalid)
  }

  function next(element: HTMLFormElement) {
    if (invalidStep(element, step) >= 0) { focusStep(element, true); return }
    const error = step === 0 && (Number(form.birthYear) > 2012 || (form.birthYear === '2012' && !ageConfirmed))
      ? '만 14세 이상인지 확인해 주세요.'
      : step === 2 && guestIntakeOrigin && !phoneVerified ? '학생 휴대폰 인증을 완료해 주세요.'
      : step === 3 && !cells.size ? '정규수업이 가능한 시간을 한 칸 이상 선택해 주세요.' : ''
    setSubmitError(error)
    if (!error) move(step + 1, element)
  }

  async function phoneAction(action: 'start' | 'verify') {
    if (busy.current) return
    busy.current = true
    setPhoneBusy(true)
    setPhoneMessage('')
    try {
      if (action === 'start') {
        resetVerification()
        setChallenge(await guestIntake<PhoneChallenge>('start', { phone: form.contact }))
        operation.current = crypto.randomUUID()
        setPhoneMessage('10분 안에 인증번호를 확인해 주세요.')
      } else if (challenge) {
        await guestIntake('verify', { challengeId: challenge.challengeId, proof: challenge.proof, code: phoneCode })
        setPhoneVerified(true)
        setPhoneMessage('학생 휴대폰 확인을 완료했어요.')
      }
    } catch (error) {
      setPhoneMessage(error instanceof Error ? error.message : '휴대폰을 확인하지 못했어요. 다시 시도해 주세요.')
    } finally {
      busy.current = false
      setPhoneBusy(false)
    }
  }

  async function handleSubmit(event: React.FormEvent) {
    event.preventDefault()
    if (busy.current) return
    const element = event.currentTarget as HTMLFormElement
    if (step < titles.length - 1) { next(element); return }
    const invalid = invalidStep(element)
    if (invalid >= 0) { move(invalid, element, true); return }
    const fields = new FormData(element)
    const matchingProfile = readStudentProfile({
      version: 1, availability, allowsLate, preferredDays,
      answers: readAnswers(fields), goal: fields.get('goal') ?? 'none',
    })
    if (!matchingProfile) { setSubmitError('가능 시간과 수업 방식 응답을 확인해 주세요.'); return }
    if (!canSubmit) { setSubmitError('신청 필수 항목을 확인해 주세요.'); return }

    // 백엔드 연결 전에는 신청 내용을 정리해 인스타 DM으로 보내도록 안내합니다.
    if (!isBackendReady && !guestIntakeOrigin) {
      setStatus('done')
      return
    }

    setStatus('sending')
    setSubmitError('')
    busy.current = true
    try {
      if (guestIntakeOrigin && challenge) {
        const accepted = await guestIntake<GuestReceipt>('submit', { challengeId: challenge.challengeId, proof: challenge.proof, operationId: operation.current,
          application: { ...form, availability, matchingProfile, consent: agreed, ageConfirmed } })
        setReceipt(accepted)
      } else if (!guestIntakeOrigin) {
        await submitApplication({ ...form, matchingProfile, name: form.name.trim(), contact: form.contact.trim() })
      } else return
      setStatus('done')
    } catch (error) {
      if (guestIntakeOrigin && error instanceof Error) setSubmitError(error.message)
      setStatus('error')
    } finally {
      busy.current = false
    }
  }

  async function copyDmText() {
    try {
      await navigator.clipboard.writeText(buildDmText(form))
      setCopied(true)
      setTimeout(() => setCopied(false), 2000)
    } catch {
      setCopied(false)
    }
  }

  if (status === 'done') {
    return (
      <Section id="apply" tone="dark">
        <div className="apply-done">
          <div className="apply-done-icon" aria-hidden="true">
            <Check size={28} />
          </div>

          {receipt ? (
            <>
              <h2>신청을 접수했어요</h2>
              {receipt.developmentInvite && <div className="apply-terms">
                <p><strong>개발용 초대</strong></p><p>학생 코드 <strong>{receipt.developmentInvite.code}</strong></p>
                <p>만료 {new Intl.DateTimeFormat('ko-KR', { dateStyle: 'short', timeStyle: 'short', timeZone: 'Asia/Seoul' }).format(new Date(receipt.inviteExpiresAt))} (한국 시간)</p>
                <a className="btn btn-primary" href={receipt.developmentInvite.url}>게스트 가입 열기</a>
              </div>}
            </>
          ) : isBackendReady ? (
            <>
              <h2>신청이 접수되었습니다</h2>
              <p>
                {form.name}님, 감사합니다. 남겨주신 연락처로 순서대로 연락드리겠습니다.
                <br />
                급하시면 인스타그램 DM으로 편하게 문의해주세요.
              </p>
            </>
          ) : (
            <>
              <h2>거의 다 됐습니다</h2>
              <p>
                아래 내용을 복사해 인스타그램 DM으로 보내주시면 접수됩니다.
                <br />
                순서대로 확인하고 연락드리겠습니다.
              </p>
              <pre className="apply-dm">{buildDmText(form)}</pre>
              <button type="button" className="btn btn-ghost" onClick={copyDmText}>
                {copied ? <Check size={16} /> : <Copy size={16} />}
                {copied ? '복사했습니다' : '내용 복사하기'}
              </button>
            </>
          )}

          <div className="apply-done-actions">
            <a className="btn btn-primary" href={site.instagram} target="_blank" rel="noreferrer">
              <Instagram size={16} />
              인스타그램 DM 열기
            </a>
            <button
              type="button"
              className="btn btn-ghost"
              onClick={() => {
                setForm(EMPTY)
                setAgreed(false)
                setAgeConfirmed(false)
                setCells(new Set())
                setAllowsLate(false)
                setPreferredDays([])
                setStep(0)
                setSubmitError('')
                resetVerification()
                setReceipt(undefined)
                setStatus('idle')
              }}
            >
              다시 작성하기
            </button>
          </div>
        </div>
      </Section>
    )
  }

  const formEl = (
    <form className="apply-form intake-form" noValidate onSubmit={handleSubmit}>
      <StepPanel titles={titles} step={step}>{[<>
      {/* 신청은 시범 수업 하나입니다. 전에는 '수업 등록 / 진단 결과 / 정밀' 셋 중
          고르게 해서, 무엇을 신청하는지 오히려 헷갈렸습니다. */}
      <div className="apply-trial">
        <div className="apply-trial-head">
          <strong>시범 수업</strong>
          <span>{trialLesson.duration} / {trialLesson.price}</span>
        </div>
        <p className="apply-trial-description">배정된 튜터와 함께 Teamlesson 자체 진단 문제를 풀어 봅니다.</p>
        <ul className="apply-trial-notes">
          <li>시범 수업을 마친 뒤 단순 변심에 따른 환불은 제한됩니다.</li>
        </ul>
      </div>

      {pricing.plans.length > 0 && (
        <label className="field apply-plan">
          <span className="field-label">희망 수업</span>
          <select value={form.plan} onChange={(e) => set('plan', e.target.value)}>
            <option value="">아직 정하지 못했어요</option>
            {pricing.plans.map((plan) => (
              <option key={plan.name} value={plan.name}>
                {plan.name} ({plan.price})
              </option>
            ))}
          </select>
        </label>
      )}

        <label className="field"><span className="field-label">이름 <em>필수</em></span>
          <input type="text" value={form.name} onChange={(e) => set('name', e.target.value)} placeholder="학생 이름 혹은 별명을 적어주세요." maxLength={40}  required />
        </label>
        <label className="field"><span className="field-label">상태 <em>필수</em></span><select value={form.grade} onChange={(e) => set('grade', e.target.value)} required><option value="">선택해주세요</option>{GRADES.map((value) => <option key={value} value={value}>{value}</option>)}</select></label>
        <label className="field">
          <span className="field-label">출생 연도 <em>필수</em></span>
          <select value={form.birthYear} onChange={(e) => set('birthYear', e.target.value)} required>
            <option value="">선택해주세요</option>
            {BIRTH_YEARS.map((year) => <option key={year} value={year}>{year}</option>)}
          </select>
        </label>
        {Number(form.birthYear) >= 2012 && <div className="agree"><span>만 14세 미만 학생은 법정대리인 동의 확인이 필요합니다. 보호자께서 <a href={site.instagram} target="_blank" rel="noreferrer">인스타그램 DM</a>으로 먼저 문의해주세요.</span></div>}
        {form.birthYear === '2012' && <label className="agree"><input type="checkbox" checked={ageConfirmed} onChange={e => setAgeConfirmed(e.target.checked)} required /><span>생일이 지나 만 14세 이상입니다.</span></label>}
        <label className="field"><span className="field-label">성별 (선택)</span><select value={form.gender} onChange={(e) => set('gender', e.target.value)} ><option value="">선택해주세요</option>{['여성', '남성', '공개하지 않음'].map((value) => <option key={value} value={value}>{value}</option>)}</select></label>
        </>, <>
        <label className="field"><span className="field-label">희망 과목 <em>필수</em></span><select value={form.course} onChange={(e) => set('course', e.target.value)} required><option value="">선택해주세요</option>{COURSES.map((value) => <option key={value} value={value}>{value}</option>)}</select></label>
        <label className="field"><span className="field-label">최근 모의고사 등급 (선택)</span><select value={form.recentGrade} onChange={(e) => set('recentGrade', e.target.value)} ><option value="">선택해주세요</option>{RECENT_GRADES.map((value) => <option key={value} value={value}>{value}</option>)}</select></label>
        <label className="field"><span className="field-label">최근 응시한 모의고사명/원점수 (선택)</span>
          <input type="text" value={form.recentExam} onChange={(e) => set('recentExam', e.target.value)} placeholder="예) 2026학년도 고2 9월 모의고사 / 30점대" maxLength={200}   />
        </label>
        <label className="field"><span className="field-label">현재 수학 상황 및 요청 사항 <em>필수</em></span>
          <textarea value={form.level} onChange={(e) => set('level', e.target.value)} placeholder="예) 중학교 때부터 놓았다가 두 달 전부터 동네 학원에서 OO 교재로 대수 지수로그 진도 나가고 있습니다." maxLength={500} rows={4} required />
        </label>
        </>, <>
        {guestIntakeOrigin ? <fieldset className="field intake-verification">
          <legend className="field-label">학생 휴대폰 인증 <em>필수</em></legend>
          <label className="field"><span className="field-label">학생 휴대폰 번호</span>
            <input type="tel" autoComplete="tel" placeholder="01012345678" maxLength={16} required value={form.contact} disabled={phoneBusy || status === 'sending'}
              onChange={event => { set('contact', event.target.value); resetVerification() }} />
          </label>
          <button className="btn btn-ghost" type="button" disabled={!form.contact.trim() || phoneBusy || status === 'sending'} onClick={() => void phoneAction('start')}>{challenge ? '인증번호 다시 요청' : '인증번호 요청'}</button>
          {challenge?.developmentCode && !phoneVerified && <p>개발용 인증번호 <strong>{challenge.developmentCode}</strong></p>}
          {challenge && !phoneVerified && <>
            <label className="field"><span className="field-label">인증번호</span><input type="text" inputMode="numeric" autoComplete="one-time-code" maxLength={6} value={phoneCode} onChange={event => setPhoneCode(event.target.value)} /></label>
            <button className="btn btn-ghost" type="button" disabled={phoneBusy || !/^\d{6}$/.test(phoneCode)} onClick={() => void phoneAction('verify')}>인증 확인</button>
          </>}
          <p role="status">{phoneBusy ? '확인하고 있어요.' : phoneMessage}</p>
        </fieldset> : <label className="field"><span className="field-label">학생 연락처 <em>필수</em></span>
          <input type="text" value={form.contact} onChange={(e) => set('contact', e.target.value)} placeholder="전화번호, 카카오 ID, 인스타 아이디 등" maxLength={120}  required />
        </label>}
        <label className="field"><span className="field-label">학부모 연락처 (중학생과 고등학생은 필수)</span><input type="text" value={form.guardianContact} onChange={(e) => set('guardianContact', e.target.value)} placeholder="학부모님 연락처를 남겨주세요" maxLength={120} required={['고1', '고2', '고3', '중등'].includes(form.grade)} /></label>
        <label className="field"><span className="field-label">어떻게 알고 오셨나요? <em>필수</em></span><select value={form.source} onChange={(e) => set('source', e.target.value)} required><option value="">선택해주세요</option>{SOURCES.map(({ value, label }) => <option key={value} value={value}>{label}</option>)}</select></label>
        <label className="field"><span className="field-label">남기고 싶은 말 (선택)</span>
          <textarea value={form.message} onChange={(e) => set('message', e.target.value)} placeholder="추가로 전하실 내용이 있다면 적어주세요" maxLength={2000} rows={4}  />
        </label>
        </>,
        <AvailabilityGrid cells={cells} onCells={setCells} allowsLate={allowsLate} onAllowsLate={setAllowsLate}
          preferredDays={preferredDays} onPreferredDays={setPreferredDays} />,
        <StyleQuestions />,
        <>
        <details className="consent-details"><summary>작성한 신청 내용 보기</summary>
          <p><strong>{form.name}</strong> ({form.grade}), {form.course}, {form.plan || '희망 수업 미정'}</p>
          <p><strong>학생 연락처</strong> {form.contact}</p>
          {form.guardianContact && <p><strong>학부모 연락처</strong> {form.guardianContact}</p>}
          <p><strong>가능 시간</strong> {availability.map(slot => `${days[slot.day - 1]} ${slot.start}–${slot.end}`).join(", ")}</p>
        </details>
        <label className="agree"><input type="checkbox" checked={form.tuitionConfirmed} onChange={(e) => set('tuitionConfirmed', e.target.checked)} required /><span>수강료 정보를 확인하셨습니까? (필수)</span></label>
        <details className="apply-terms apply-payment-highlight"><summary className="field-label">정규 수업 결제 및 환불 안내</summary><ul><li>정규 수강료는 <strong>4주 단위로 수업 시작 전 계좌이체</strong>합니다.</li><li>중단 전에 미리 알려주시면 <strong>사유와 관계없이 중단</strong>할 수 있습니다.</li><li>중단 시 납부 금액에서 <strong>실제로 진행한 수업분만 공제</strong>하고 나머지를 환불합니다. 별도 중단 위약금은 없습니다.</li></ul></details><label className="agree"><input type="checkbox" checked={form.paymentTermsAgreed} onChange={e=>set('paymentTermsAgreed',e.target.checked)} required /><span>정규 수업 등록 시 적용되는 결제 및 환불 조건을 확인하고 동의합니다. (필수)</span></label>
        <label className="agree"><input type="checkbox" checked={agreed} onChange={(e) => setAgreed(e.target.checked)} required /><span>개인정보 수집 및 이용에 동의합니다. (필수)</span></label>
        <details className="consent-details"><summary>개인정보 수집 및 이용 안내 보기</summary><p>수집 및 이용자: 팀레슨. 목적: 상담 연락, 수업 안내 및 LMS에서의 신청 관리. 필수 항목: 이름 또는 별명, 상태, 출생 연도, 희망 과목, 현재 수학 상황 및 요청 사항, 학생 연락처, 유입 경로, 중학생과 고등학생의 학부모 연락처, 정규 수업이 가능한 요일과 시간, 수업 방식 응답{guestIntakeOrigin ? ', 휴대폰 인증 확인 내역' : ''}. 선택 항목: 성별, 최근 모의고사 등급, 시험명, 원점수, 그 외 제공한 학부모 연락처, 선호 요일, 추가 지도와 남긴 말. 보유기간: 상담 종료 후 90일 이내 파기하며, 수업 등록 시 수강에 필요한 정보는 별도 안내 후 관리합니다. 동의를 거부할 수 있으나 신청서 접수는 제한됩니다. 선택 항목은 입력하지 않아도 신청할 수 있습니다.</p></details>

        <fieldset className="field"><legend className="field-label">Teamlesson 소식 받아보기 (선택)</legend>
          <details className="consent-details"><summary>광고 수신 및 개인정보 이용 안내 보기</summary><p className="agree">Teamlesson 수업과 이벤트 광고에는 선택한 본인 휴대전화번호 또는 이메일만 사용합니다.<br />상담 종료 후 90일 이내 또는 동의 철회 시 파기합니다. 동의하지 않아도 불이익은 없습니다.</p><p>수집 및 이용자: 팀레슨. 목적: 수업, 강좌, 이벤트 광고 발송. 항목: 선택한 채널의 본인 휴대전화번호 또는 이메일 주소. 보유기간: 상담 종료 후 90일 이내 또는 동의 철회 시까지. 선택 동의는 거부할 수 있으며 상담이나 수업 신청에 불이익이 없습니다. 학부모 연락처는 광고에 사용하지 않습니다. 메시지의 수신 거부 안내 또는 <a href="mailto:soismoi12@snu.ac.kr">soismoi12@snu.ac.kr</a>로 언제든 철회를 요청할 수 있습니다.</p></details>
          <label className="agree"><input type="checkbox" checked={form.marketingSms} onChange={e => { set('marketingSms', e.target.checked); if (!e.target.checked) set('marketingPhone', ''); }} /><span>문자(SMS) 광고 수신과 개인정보 이용에 동의합니다.</span></label>
          {form.marketingSms && <label className="field"><span className="field-label">광고 수신용 본인 휴대전화번호</span><input type="text" inputMode="tel" autoComplete="tel" value={form.marketingPhone} onChange={e=>set('marketingPhone',e.target.value)} placeholder="본인 명의 휴대전화번호 (예: 01012345678)" maxLength={20} required /></label>}
          <label className="agree"><input type="checkbox" checked={form.marketingEmail} onChange={e => { set('marketingEmail', e.target.checked); if (!e.target.checked) set('marketingEmailAddress', ''); }} /><span>이메일 광고 수신과 개인정보 이용에 동의합니다.</span></label>
          {form.marketingEmail && <label className="field"><span className="field-label">광고 수신용 본인 이메일</span><input type="text" inputMode="email" autoComplete="email" value={form.marketingEmailAddress} onChange={e=>set('marketingEmailAddress',e.target.value)} placeholder="name@example.com" maxLength={254} required /></label>}
        </fieldset>

        </>,
      ]}</StepPanel>
        {(status === 'error' || submitError) && (
          <p className="apply-error" role="alert">
            {submitError || '전송에 실패했습니다. 잠시 후 다시 시도하시거나'}{' '}
            <a href={site.instagram} target="_blank" rel="noreferrer">
              인스타그램 DM
            </a>
            으로 문의해주세요.
          </p>
        )}

      <div className="intake-footer">
        {step > 0 && <button type="button" className="btn btn-ghost" disabled={status === 'sending'} onClick={event => {
          setSubmitError('')
          if (event.currentTarget.form) move(step - 1, event.currentTarget.form)
        }}>← 이전</button>}
        {step < titles.length - 1
          ? <button className="btn btn-primary" type="button" onClick={event => { if (event.currentTarget.form) next(event.currentTarget.form) }}>다음 →</button>
          : <button className="btn btn-primary" type="submit" disabled={status === 'sending'}>
            {status === 'sending' ? <><Loader2 size={18} className="spin" /> 보내는 중…</> : <><Send size={18} /> 시범 수업 신청하기</>}
          </button>}
      </div>
    </form>
  )

  return (
    <Section
      id="apply"
      tone="dark"
      eyebrow={applyCopy.eyebrow}
      title={applyCopy.title}
      lead="신청서를 남기시면 순서대로 연락드립니다."
    >
      {formEl}
    </Section>
  )
}
