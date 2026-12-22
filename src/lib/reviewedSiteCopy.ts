import type { SiteContent } from '../content'
import { storyComparisonClosing, storyComparisonIntro, storyComparisonTitle, storyIntroduction } from '../storyManifesto'
import { trialLesson } from '../trialLesson'

const trialPriceDetails = '시범 수업 요금과 환불 조건은 신청서에서 확인할 수 있습니다.'

function reviewTrialCopy(copy: string) {
  const priorDescription = '사이트에서 혼자 푸는 진단 테스트는 무료입니다. 튜터와 함께하는 진단 테스트 겸 시범 수업은 '
    + trialLesson.duration + ' ' + trialLesson.price + '입니다.'
  return copy
    .replace(/정규 수업에 등록(?:하면|하시면) 납부하신 시범 수업비(?: [0-9,]+원(?:을)?)?(?:를|을)? 전액 환급합니다\./g, '')
    .replace(/28,?000원|2만\s*8천\s*원/g, trialLesson.price)
    .replaceAll(priorDescription, trialLesson.description)
    .replaceAll(trialLesson.refundPolicy, trialPriceDetails)
    .replace(/무료\s+시범\s*수업\s*\(40\s*분\)/g, '시범 수업')
    .replace(/(시범\s*수업)\s*\(40\s*분\s*(?:[,·]\s*(?:무료|28[,. ]?000\s*원|2만\s*8천\s*원))?\)/g, '$1')
}

const hourlyRates: Record<string, { price: string; previous: string; current: string }> = {
  '주 1회': { price: '195,000원', previous: '시간당 약 24,000원', current: '시간당 약 24,400원' },
  '주 2회': { price: '375,000원', previous: '시간당 약 23,500원', current: '시간당 약 23,400원' },
  '주 2회 집중': { price: '555,000원', previous: '시간당 약 23,000원', current: '시간당 약 23,100원' },
}

/** 이미 저장된 문구에는 해당하는 기존 표현만 고칩니다. 관리자 화면에서 저장하면 정정값도 저장됩니다. */
export function reviewSavedSiteCopy(content: SiteContent): SiteContent {
  const { hero, site, material, storyManifesto, sections, pricing, process, positioning, consulting, apply } = content
  const format = (copy: string) => copy.replaceAll('1:1 수능수학 과외', '수능수학 1:1 화상 수업')
  const bookName = (copy: string) => copy.replaceAll('Checklist pre', 'Checklist Pre')
  const bookImage = (image: { src: string; alt: string }) => ({ ...image, alt: bookName(image.alt ?? '') })

  return {
    ...content,
    site: { ...site, tagline: format(site.tagline), description: format(site.description) },
    hero: {
      ...hero,
      lead: format(hero.lead),
      badges: hero.badges.map((badge) => badge
        .replace('전국 어디서나 1:1과외', '전국 어디서나 1:1 과외')
        .replace('1:1 과외', '1:1 화상 수업')
        .replace('쌤들이 제작한', '선생님들이 제작한')),
    },
    material: {
      ...material,
      paragraphs: material.paragraphs.map((text) => text.replace(
        '최선을 다해 Teamlesson을 따라온다면 저희가 결과를 보장하겠습니다.',
        '최선을 다해 Teamlesson을 따라와 주시면, 후회하지 않으실 겁니다.',
      )),
      books: material.books.map((book) => ({
        ...book, title: bookName(book.title),
        ...(Array.isArray(book.gallery) ? { gallery: book.gallery.map(bookImage) } : {}),
      })),
      images: material.images.map(bookImage),
    },
    sections: {
      ...sections,
      curriculum: {
        ...sections.curriculum,
        lead: sections.curriculum.lead.replace(
          /Pre과정에서 기초를 채우고 대수와 미적분1(?:으)?로 넘어갑니다\./g,
          'Pre과정에서 기초를 채우고 대수·미적분1, 확률과 통계로 넘어갑니다.',
        ),
      },
    },
    curriculum: content.curriculum.map((course) => ({
      ...course,
      material: typeof course.material === 'string' ? bookName(course.material) : course.material,
      body: course.code === '확률과 통계'
        ? course.body.replace('22년도 개정 확률과 통계입니다', '2022 개정 교육과정의 확률과 통계입니다')
        : course.body,
    })),
    reviews: content.reviews.map((review) => review.who.trim() === '26년 상반기 고3 박O원'
      ? { ...review, quote: review.quote.replace('결과는 보장되어 있습니다.', '수업은 보장되어 있습니다.') }
      : review),
    faqs: content.faqs.map((faq) => {
      const answer = faq.a
        .replaceAll('미적분1으로', '미적분1로')
        .replaceAll('진단테스트와 시범수업', '진단 테스트와 시범 수업')
        .replaceAll('1:1 화상 과외로 수업을', '1:1 화상 수업을')
        .replaceAll('1:1 화상 과외', '1:1 화상 수업')
        .replace(
          '진단 테스트와 시범 수업 이후 수업이 성사된다면, 튜터가 배정됩니다.\n튜터와 시간을 협의하여 1:1 화상 수업을 진행합니다.',
          `${trialLesson.assignment}\n정규 수업에 등록하시면 튜터와 일정을 협의해 1:1 화상 수업을 진행합니다.`,
        )
        .replaceAll('한 번 선생님을 바꿀 수 있습니다', '선생님을 한 번 바꿀 수 있습니다')
        .replaceAll('아래 신청 폼을 남겨주시면', '시범 수업 신청서를 남겨주시면')
        .replace(
          '진단 테스트와 상담까지는 비용이 들지 않으니, 결과를 보고 시작할지 정하셔도 됩니다.',
          trialLesson.description,
        )
        .replace(
          '진단 테스트로 현재 상태를 먼저 확인하신다면, 결과를 바탕으로 자세한 상담 도와드리겠습니다.',
          '사이트의 무료 진단 테스트로 현재 상태를 먼저 확인하실 수 있습니다.',
        )
        .replace('진단 테스트 및 상담을 받아보시면 되겠습니다.', '사이트의 무료 진단 테스트를 먼저 풀어 보세요.')
      return { ...faq, q: reviewTrialCopy(faq.q), a: reviewTrialCopy(answer) }
    }),
    pricing: {
      ...pricing,
      lead: pricing.lead
        .replace(/^"시중에서 가장 낮은 가격에 가장 높은 품질의 수업을 공급하자\." 저희의 철학입니다\.\s*/, '')
        .replaceAll('1:1 화상 진행합니다.', '1:1 화상 수업을 진행합니다.')
        .replaceAll('1:1 비대면 수업을 진행합니다.', '1:1 화상 수업을 진행합니다.'),
      plans: pricing.plans.map((plan) => {
        const rate = hourlyRates[plan.name]
        return rate?.price === plan.price && rate.previous === plan.hourly
          ? { ...plan, hourly: rate.current }
          : plan
      }),
      notes: pricing.notes.map((note) => reviewTrialCopy(note.replace(
        '진단 테스트는 무료입니다. 시범 수업(40분, 무료)에서 시작점을 정한 뒤 등록합니다.',
        trialLesson.description,
      ))),
    },
    process: {
      ...process,
      note: process.note
        .replace('웹사이트의 진단 테스트를 응시한', '웹사이트의 무료 진단 테스트에 응시한')
        .replace('웹사이트의 진단 테스트에 응시한', '웹사이트의 무료 진단 테스트에 응시한'),
      steps: process.steps.map((step) => ({
        ...step,
        title: reviewTrialCopy(step.title),
        desc: step.desc && reviewTrialCopy(step.desc.replace('Teamlesson의 비대면 수업 플랫폼으로 진행됩니다.', 'Teamlesson의 플랫폼에서 1:1 화상 수업으로 진행합니다.')),
      })),
    },
    positioning: {
      ...positioning,
      rows: positioning.rows.map((row) => row.point === '대상'
        ? { ...row, others: row.others.replace('이미 기초가 잡혀있는', '이미 기초가 잡혀 있는') }
        : row),
    },
    news: content.news.map((item) => item.title === 'Teamlesson 무료 세미나 개최'
      ? { ...item, body: item.body.replace('중고등학생들을', '중·고등학생들을').replace('수학특강', '수학 특강') }
      : item),
    leads: content.leads.map((teacher) => {
      if (teacher.name === '김준식') {
        return {
          ...teacher,
          lines: teacher.lines.map((line) => line
            .replace('전교 4등졸', '전교 4등 졸업')
            .replace('QNA 조교', 'Q&A 조교')
            .replace('26-2 서울대학교 전액장학생', '2026-2학기 서울대학교 전액 장학생')),
        }
      }
      return teacher.name === '조동희'
        ? { ...teacher, lines: teacher.lines.map((line) => line.replace('전교 6등졸', '전교 6등 졸업')) }
        : teacher
    }),
    storyManifesto: {
      ...storyManifesto,
      cta: storyManifesto.cta.replace(
        '가장 낮은 가격에 <중하위권을 위한 최적의 수학 수업>을 드립니다.',
        storyIntroduction,
      ).replace(
        '자체 교재로 <중하위권을 위한 1:1 수학 수업>을 진행합니다.',
        storyIntroduction,
      ).replace(
        '<중하위권을 위한 최적의 수학 수업>을 드립니다.',
        storyIntroduction,
      ),
      chapters: storyManifesto.chapters.map((chapter) => ({
        ...chapter,
        title: chapter.title.replace('그런데, 정말 <가장 저렴할까요?>', storyComparisonTitle),
        body: chapter.body
          .replace(
            /^그런데, 정말 시중에 있는 수업 중 <가장 저렴>할까요\?\s*‘온라인 화상 수업’의 경우 네 가지를 따져보시면 됩니다\./,
            storyComparisonIntro,
          )
          .replace(
            '위의 네 가지 조건을 바탕으로 시중의 다양한 서비스들과 Teamlesson을 비교해보신다면, 누구든 알 수 있습니다.',
            storyComparisonClosing,
          )
          .replace('학교 체육시간에 손가락을 다쳐', '학교 체육 시간에 손가락을 다쳐')
          .replace('교육의 방향을 왜곡시키는 사교육', '교육의 방향을 왜곡하는 사교육'),
        secondImageAlt: chapter.secondImageAlt?.replace('직접 집필한 Checklist 수학2 교재', '직접 집필한 Checklist 미적분1 교재'),
      })),
    },
    consulting: {
      ...consulting,
      desc: consulting.desc.replace(
        '위 결과는 지금 수준을 대략 짚어주는 수준입니다.',
        '위 결과는 지금 수준을 대략 짚어 주는 정도입니다.',
      ),
    },
    apply: {
      ...apply,
      sub: reviewTrialCopy(apply.sub.replace(
        '40분 시범 수업(무료)에서 튜터와 같이 문제를 풀어 보고 시작점을 찾습니다.',
        trialLesson.description,
      )),
    },
  }
}
