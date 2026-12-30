# One counted event for one achievement and user. The unique index makes a
# redelivered event count once, whatever its contribution.
class AchievementEventReceipt < ActiveRecord::Base
  validates :achievement_type, presence: true
  validates :event_id, presence: true, length: { is: 36 }
end
