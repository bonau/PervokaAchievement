# Everything an installation can see: stored rows, scores, texts and REST.
def pervoka_snapshot
  # Columns of a delivery attempt that a claim changes on purpose.
  volatile = %w[updated_at notification_claim_token notification_claimed_at]
  rows = [Achievement, AchievementSetting, AchievementProgress, AchievementIdentity, AchievementEventReceipt,
          CustomAchievementRule, CustomAchievementReceipt, FirstAchievementOccurrence].to_h do |model|
    [model.name, model.order(:id).map { |row| row.attributes.except(*volatile) }]
  end
  awards = Achievement.order(:id).map do |award|
    definition = award.definition
    # v1.6 showed "Translation missing" for a row without any identity.
    untyped = award[:type].blank? && award.custom_achievement_rule_id.nil?
    texts = %i[title description quote].map { |field| Achievement.text_for(award, field) } unless untyped
    [award.id, award.achievement_key, definition.name, definition.category, definition.tier, definition.effective_points, texts]
  end
  Setting.rest_api_enabled = '1'
  admin = User.find_by!(login: 'admin')
  session = ActionDispatch::Integration::Session.new(Rails.application)
  rest = ['/achievements.json', '/achievements/leaderboard.json'].to_h do |path|
    session.get(path, params: { key: admin.api_key })
    abort "REST #{path}: #{session.response.status}" unless session.response.status == 200
    [path, JSON.parse(session.response.body)]
  end
  JSON.parse({ rows: rows, awards: awards, rest: rest,
               scores: User.where(type: 'User').order(:id).map { |user| [user.id, user.achievement_score] } }.to_json)
end

def pervoka_compare(expected, label)
  actual = pervoka_snapshot
  return puts("#{label}: identical") if actual == expected

  expected.each_key do |part|
    next if actual[part] == expected[part]

    warn "#{part} expected: #{expected[part].to_json[0, 3000]}"
    warn "#{part} actual:   #{actual[part].to_json[0, 3000]}"
  end
  abort "#{label}: data or presentation changed"
end
