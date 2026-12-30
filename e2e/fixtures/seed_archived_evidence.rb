# Synthetic browser evidence only; this file is not part of the candidate.
actor = User.find_by!(login: 'admin')
now = Time.current
types = [nil, '', 'Achievement', 'RetiredAchievement', 'RetiredAchievement', '<b>literal</b>', 'Archived' + 'X' * 100 + 'Achievement']
Achievement.insert_all!(types.map { |type| { user_id: actor.id, type: type, created_at: now, updated_at: now, notified_at: now } })
puts 'E2E: synthesized archived awards for screenshot review'
