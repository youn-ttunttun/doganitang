export const courses = {
  foundation: "Pre (기초부터)", algebra: "대수", calculus: "미적분1", probability_statistics: "확률과 통계",
} as const;

export const styleChoices = {
  lessonFocus: {
    foundation: "기초 개념부터 차근차근",
    concept_map: "단원 흐름과 개념의 연결",
    problem_practice: "실전 문제 풀이와 오답 분석",
  },
  whenStuck: {
    worked_example: "비슷한 예제를 단계별로 설명하기",
    guided_hints: "질문과 힌트로 이어서 풀기",
    review_attempt: "풀이를 설명하고 막힌 지점 짚기",
  },
  followUp: {
    clear_checkpoint: "목표와 기한을 정하고 다음 수업에서 확인하기",
    small_restart: "이유를 살피고 작은 목표로 다시 시작하기",
    review_together: "지난 계획과 결과를 함께 보고 조정하기",
  },
} as const;

export const goals = {
  math_study_plan: "내신과 수능 대비 수학 학습 계획",
  early_admission_math_planning: "학생부종합전형 관련 수학 활동과 학습 계획",
  cross_subject_time: "다른 과목과의 학습 시간 배분",
} as const;

export const days = ["월", "화", "수", "목", "금", "토", "일"];
export type WeeklySlot = { day: number; start: string; end: string };
type StyleCatalog = typeof styleChoices;
export type StyleKey = keyof StyleCatalog;
type StyleAnswers = { [K in StyleKey]: keyof StyleCatalog[K] };
export type StudentAnswers = { [K in StyleKey]: StyleAnswers[K] | "any" };
export type Goal = keyof typeof goals;
export type StudentProfile = {
  version: 1; availability: WeeklySlot[]; preferredDays: number[]; allowsLate: boolean;
  answers: StudentAnswers; goal: Goal | "none";
};
export type TutorProfile = {
  version: 1; availability: WeeklySlot[]; allowsLate: boolean; answers: StyleAnswers;
  courseIds: (keyof typeof courses)[]; goalIds: Goal[];
};

function has<T extends object>(table: T, key: unknown): key is keyof T {
  return typeof key === "string" && Object.prototype.hasOwnProperty.call(table, key);
}

function record(value: unknown): Record<string, unknown> | null {
  return value && typeof value === "object" && !Array.isArray(value) ? value as Record<string, unknown> : null;
}

export function validSlots(value: unknown): value is WeeklySlot[] {
  if (!Array.isArray(value) || value.length < 1 || value.length > 168) return false;
  const clock = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
  const slots = value.map(record);
  if (!slots.every(s => s !== null && Object.keys(s).length === 3 &&
      Number.isInteger(s.day) && Number(s.day) >= 1 && Number(s.day) <= 7 &&
      typeof s.start === "string" && clock.test(s.start) && typeof s.end === "string" &&
      (s.end === "24:00" || clock.test(s.end)) && s.start < s.end)) return false;
  const ordered = (value as WeeklySlot[]).slice().sort((a, b) => a.day - b.day || a.start.localeCompare(b.start));
  return ordered.every((s, i) => i === 0 || s.day !== ordered[i - 1].day || s.start >= ordered[i - 1].end);
}

function validAnswers(value: unknown, allowAny: boolean) {
  const answers = record(value);
  return answers !== null && Object.keys(answers).length === 3 &&
    (Object.keys(styleChoices) as StyleKey[]).every(key => (allowAny && answers[key] === "any") || has(styleChoices[key], answers[key]));
}

function baseProfile(input: unknown) {
  const v = record(input);
  if (!v || v.version !== 1 || typeof v.allowsLate !== "boolean" || !validSlots(v.availability)) return null;
  if (v.availability.some(slot => !/:(?:00|30)$/.test(slot.start) || !/:(?:00|30)$/.test(slot.end) ||
      (!v.allowsLate && (slot.start < "06:00" || slot.end > "22:00")))) return null;
  return v as Record<string, unknown> & { version: 1; availability: WeeklySlot[]; allowsLate: boolean };
}

export function readStudentProfile(input: unknown): StudentProfile | null {
  const v = baseProfile(input);
  if (!v || !validAnswers(v.answers, true) || (!has(goals, v.goal) && v.goal !== "none") ||
      !Array.isArray(v.preferredDays) || new Set(v.preferredDays).size !== v.preferredDays.length ||
      !v.preferredDays.every(day => v.availability.some(slot => slot.day === day))) return null;
  return { version: 1, availability: v.availability, allowsLate: v.allowsLate,
    preferredDays: v.preferredDays, answers: v.answers as StudentAnswers, goal: v.goal };
}

export function readTutorProfile(input: unknown): TutorProfile | null {
  const v = baseProfile(input);
  if (!v || !validAnswers(v.answers, false) || !Array.isArray(v.courseIds) || v.courseIds.length < 1 ||
      new Set(v.courseIds).size !== v.courseIds.length || !v.courseIds.every(key => has(courses, key)) ||
      !Array.isArray(v.goalIds) || new Set(v.goalIds).size !== v.goalIds.length || !v.goalIds.every(key => has(goals, key))) return null;
  return { version: 1, availability: v.availability, allowsLate: v.allowsLate,
    answers: v.answers as StyleAnswers, courseIds: v.courseIds, goalIds: v.goalIds };
}

export function parseProfileJson(value: unknown) {
  if (typeof value !== "string" || value.length > 12000) return null;
  try { return JSON.parse(value) as unknown; } catch { return null; }
}

export function clock(minutes: number) {
  return `${String(Math.floor(minutes / 60)).padStart(2, "0")}:${String(minutes % 60).padStart(2, "0")}`;
}

export function selectedWindows(cells: ReadonlySet<number>): WeeklySlot[] {
  const windows: WeeklySlot[] = [];
  for (const cell of [...cells].sort((a, b) => a - b)) {
    const day = Math.floor(cell / 48) + 1;
    const start = clock((cell % 48) * 30);
    const end = clock((cell % 48 + 1) * 30);
    const last = windows[windows.length - 1];
    if (last?.day === day && last.end === start) last.end = end;
    else windows.push({ day, start, end });
  }
  return windows;
}

export function isLateCell(cell: number) {
  const row = cell % 48;
  return row < 12 || row >= 44;
}
