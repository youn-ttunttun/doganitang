const duration = '40분'
const price = '28,000원'
const enrollmentRefund = `정규 수업에 등록하면 납부하신 시범 수업비 ${price}을 전액 환급합니다.`

export const trialLesson = {
  duration,
  price,
  description: `사이트에서 혼자 푸는 진단 테스트는 무료입니다. 튜터와 함께하는 진단 테스트 겸 시범 수업은 ${duration} ${price}입니다.`,
  assignment: '시범 수업은 배정된 튜터와 진행합니다.',
  enrollmentRefund,
  refundPolicy: `시범 수업을 마친 뒤 단순 변심에 따른 환불은 제한됩니다. ${enrollmentRefund} 수업 전 취소와 그 밖의 환불에는 관계 법령에 따른 기준을 적용합니다.`,
}
