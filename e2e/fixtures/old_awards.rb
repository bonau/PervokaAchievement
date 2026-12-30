# Awards of an old version that nothing defines any more. The anonymous user
# holds them, so no profile, ranking or notice in the browser flow changes.
now = Time.current
names = ["OldPlugin#{'VeryLongAchievementName' * 5}", 'OldShortAchievement', '<b>OldMarkup</b>']
names.push(names.last).each do |type|
  Achievement.insert_all!([{ user_id: User.anonymous.id, type: type, created_at: now, updated_at: now }])
end
