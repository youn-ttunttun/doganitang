"use client";

import { useRef, useState, type ReactNode, type KeyboardEvent, type PointerEvent as ReactPointerEvent } from "react";
import { clock, days, goals, isLateCell, selectedWindows, styleChoices, type StyleKey } from "../../lib/intake-profile";

export function StepPanel({ titles, step, children }: { titles: string[]; step: number; children: ReactNode[] }) {
  return <>
    <header className="intake-step-head">
      <h2 id="intake-step-title" tabIndex={-1}>{titles[step]}</h2>
      <span>{step + 1} / {titles.length}단계</span>
      <div className="intake-progress" role="progressbar" aria-label="신청서 진행 단계" aria-valuemin={1} aria-valuemax={titles.length} aria-valuenow={step + 1}>
        {titles.map((title, index) => <span key={title} data-step={index === step ? "current" : index < step ? "done" : "next"} />)}
      </div>
    </header>
    {children.map((content, index) => <section key={titles[index]} data-intake-step={index} className="intake-step-body" hidden={index !== step}>{content}</section>)}
  </>;
}

export function invalidStep(form: HTMLFormElement, step?: number) {
  const sections = form.querySelectorAll<HTMLElement>("[data-intake-step]");
  return [...sections].findIndex((section, index) => (step === undefined || index === step) &&
    [...section.querySelectorAll<HTMLInputElement | HTMLSelectElement | HTMLTextAreaElement>("input,select,textarea")]
      .some(field => field.willValidate && !field.validity.valid));
}

export function focusStep(form: HTMLFormElement, error = false) {
  requestAnimationFrame(() => {
    const title = form.querySelector<HTMLElement>("#intake-step-title");
    title?.focus({ preventScroll: true });
    title?.scrollIntoView({ block: "nearest" });
    if (error) form.querySelector("section[data-intake-step]:not([hidden])")?.querySelector<HTMLInputElement>("input:invalid,select:invalid,textarea:invalid")?.reportValidity();
  });
}

const periods = [
  { label: "오전", lo: 12, hi: 24 }, { label: "오후", lo: 24, hi: 34 },
  { label: "저녁", lo: 34, hi: 44 }, { label: "심야", lo: 44, hi: 48 },
  { label: "새벽", lo: 0, hi: 12 },
];

type GridProps = {
  cells: ReadonlySet<number>; onCells: (next: Set<number>) => void;
  allowsLate: boolean; onAllowsLate: (next: boolean) => void;
  preferredDays?: number[]; onPreferredDays?: (next: number[]) => void;
};

export function AvailabilityGrid({ cells, onCells, allowsLate, onAllowsLate, preferredDays, onPreferredDays }: GridProps) {
  const [period, setPeriod] = useState(2);
  const [activeDay, setActiveDay] = useState(0);
  const selected = periods[period];
  const drag = useRef<{ start: number; value: boolean; initial: ReadonlySet<number> } | null>(null);
  const grid = useRef<HTMLDivElement>(null);
  const handledByMouseDrag = useRef(false);
  const slots = selectedWindows(cells);
  const availableDays = Array.from(new Set(slots.map(slot => slot.day)));
  const update = (next: Set<number>) => {
    onCells(next);
    if (preferredDays && onPreferredDays) {
      const nextDays = new Set([...next].map(cell => Math.floor(cell / 48) + 1));
      onPreferredDays(preferredDays.filter(day => nextDays.has(day)));
    }
  };

  function draw(end: number) {
    if (!drag.current) return;
    const { start, value, initial } = drag.current;
    const next = new Set(initial);
    const days = [Math.floor(start / 48), Math.floor(end / 48)].sort((a, b) => a - b);
    const rows = [start % 48, end % 48].sort((a, b) => a - b);
    for (let day = days[0]; day <= days[1]; day++) {
      for (let row = rows[0]; row <= rows[1]; row++) {
        const cell = day * 48 + row;
        if (allowsLate || !isLateCell(cell)) {
          if (value) next.add(cell); else next.delete(cell);
        }
      }
    }
    update(next);
  }

  function startDrag(event: ReactPointerEvent<HTMLButtonElement>, cell: number) {
    handledByMouseDrag.current = event.pointerType === "mouse" && event.button === 0;
    if (!handledByMouseDrag.current) return;
    event.preventDefault();
    event.currentTarget.focus({ preventScroll: true });
    grid.current?.setPointerCapture(event.pointerId);
    drag.current = { start: cell, value: !cells.has(cell), initial: cells };
    draw(cell);
  }

  function moveDrag(event: ReactPointerEvent<HTMLDivElement>) {
    if (!drag.current) return;
    const hit = document.elementFromPoint(event.clientX, event.clientY)?.closest<HTMLButtonElement>("[data-cell]");
    if (hit?.dataset.cell !== undefined && grid.current?.contains(hit)) draw(Number(hit.dataset.cell));
  }

  function moveFocus(event: KeyboardEvent<HTMLButtonElement>, day: number, row: number) {
    const offsets: Record<string, [number, number]> = { ArrowLeft: [-1, 0], ArrowRight: [1, 0], ArrowUp: [0, -1], ArrowDown: [0, 1] };
    const offset = offsets[event.key];
    if (!offset) return;
    event.preventDefault();
    const nextDay = day + offset[0], nextRow = row + offset[1];
    if (nextDay >= 0 && nextDay < 7 && nextRow >= selected.lo && nextRow < selected.hi) {
      grid.current?.querySelector<HTMLButtonElement>(`[data-cell="${nextDay * 48 + nextRow}"]`)?.focus();
    }
  }

  const activePeriods = allowsLate ? periods : periods.slice(0, 3);
  return <div className="intake-schedule">
    <p>가능한 시간을 30분 단위로 선택하세요. <span className="intake-drag-hint">마우스로 드래그할 수도 있어요.</span></p>
    <div className="intake-grid-tools">
      <div role="group" aria-label="시간대">
        {activePeriods.map((item, index) => <button key={item.label} type="button" className="intake-chip" aria-pressed={period === index} onClick={() => setPeriod(index)}>{item.label}</button>)}
      </div>
      <button type="button" className="intake-clear" onClick={() => update(new Set())} disabled={!cells.size}>전체 해제</button>
    </div>
    <div className="intake-day-picker" role="group" aria-label="시간을 선택할 요일">
      {days.map((day, index) =>
        <button key={day} type="button" className="intake-chip" aria-label={`${day}요일`}
          aria-pressed={activeDay === index} onClick={() => setActiveDay(index)}>{day}</button>
      )}
    </div>
    <div ref={grid} className="intake-grid" onPointerMove={moveDrag}
      onLostPointerCapture={() => { drag.current = null; }} onPointerCancel={() => { drag.current = null; }}>
      <table aria-label="매주 가능 시간 (한국 시간, 30분 단위)">
        <thead><tr><th scope="col">시간 (KST)</th>{days.map((day, index) =>
          <th scope="col" key={day} data-active-day={index === activeDay}>{day}<span className="intake-day-suffix">요일</span></th>
        )}</tr></thead>
        <tbody>{Array.from({ length: selected.hi - selected.lo }, (_, offset) => {
          const row = selected.lo + offset;
          const timeRange = `${clock(row * 30)}–${clock((row + 1) * 30)}`;
          const initialFocus = offset === 0;
          return <tr key={row}><th scope="row">{timeRange}</th>{days.map((day, index) => {
            const cell = index * 48 + row;
            return <td key={day} data-active-day={index === activeDay}><button type="button" data-cell={cell}
              tabIndex={initialFocus ? 0 : -1}
              aria-label={`${day}요일 ${timeRange}`}
              aria-pressed={cells.has(cell)} onPointerDown={event => startDrag(event, cell)}
              onKeyDown={event => moveFocus(event, index, row)} onClick={event => {
                // Some mobile browsers report a tap's click as a mouse event.
                // Skip only clicks already handled by the mouse drag.
                if (event.detail > 0 && handledByMouseDrag.current) return;
                const next = new Set(cells);
                if (next.has(cell)) next.delete(cell); else next.add(cell);
                update(next);
              }}>{cells.has(cell) ? "✓" : ""}</button></td>;
          })}</tr>;
        })}</tbody>
      </table>
    </div>
    <div className="intake-hours-summary" aria-live="polite">
      <div><strong>선택한 시간</strong><span>{availableDays.length}일 선택</span></div>
      <p>{slots.length ? slots.map(slot => `${days[slot.day - 1]} ${slot.start}–${slot.end}`).join(", ") : "아직 선택한 시간이 없어요."}</p>
    </div>
    {preferredDays && onPreferredDays && !!availableDays.length && <div className="intake-schedule-option">
      <span>선호 요일 (선택)</span><div role="group" aria-label="선호 요일">
        {availableDays.map(day => <button key={day} className="intake-chip" type="button" aria-pressed={preferredDays.includes(day)} onClick={() =>
          onPreferredDays(preferredDays.includes(day) ? preferredDays.filter(d => d !== day) : [...preferredDays, day])}>{days[day - 1]}</button>)}
      </div>
    </div>}
    <label className="intake-schedule-option">심야 수업 가능
      <input type="checkbox" checked={allowsLate} onChange={event => {
        const allowed = event.target.checked;
        if (!allowed) {
          update(new Set([...cells].filter(cell => !isLateCell(cell))));
          if (period >= 3) setPeriod(2);
        }
        onAllowsLate(allowed);
      }} />
    </label>
  </div>;
}

const prompts = {
  student: {
    lessonFocus: "수업에서 먼저 받고 싶은 도움은?",
    whenStuck: "문제에서 막혔을 때 어떤 도움이 좋나요?",
    followUp: "공부가 밀렸을 때 어떤 피드백을 원하나요?",
  },
  tutor: {
    lessonFocus: "수업에서 가장 자주 강조하는 것은?",
    whenStuck: "학생이 문제에서 막히면 주로 어떻게 돕나요?",
    followUp: "학생의 공부가 밀렸을 때 주로 어떻게 돕나요?",
  },
};

export function StyleQuestions({ tutor = false }: { tutor?: boolean }) {
  return <>
    {(Object.keys(styleChoices) as StyleKey[]).map(field => <fieldset className="intake-choices" key={field}>
      <legend>{prompts[tutor ? "tutor" : "student"][field]}</legend>
      {Object.entries(styleChoices[field]).map(([id, label]) =>
        <label key={id}><input type="radio" name={field} value={id} required />{!tutor && id === "review_attempt" ? "내 풀이를 설명하고 막힌 지점 짚기" : label}</label>)}
      {!tutor && <label><input type="radio" name={field} value="any" required />상관없어요</label>}
    </fieldset>)}
    <fieldset className="intake-choices">
      <legend>{tutor ? <>추가로 지도할 수 있는 범위 <span className="intake-legend-note">(선택 항목, 복수 선택 가능)</span></> : <>함께 받고 싶은 추가 지도 <span className="intake-legend-note">(선택)</span></>}</legend>
      {Object.entries(goals).map(([id, label]) => <label key={id}><input type={tutor ? "checkbox" : "radio"} name="goal" value={id} />{label}</label>)}
      {!tutor && <label><input type="radio" name="goal" value="none" />추가 지도 필요 없어요</label>}
    </fieldset>
  </>;
}

export function readAnswers(form: FormData) {
  return { lessonFocus: form.get("lessonFocus"), whenStuck: form.get("whenStuck"), followUp: form.get("followUp") };
}
