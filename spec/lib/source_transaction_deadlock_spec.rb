require_relative '../spec_helper'
require 'timeout'

RSpec.describe 'Source transaction database rollback', type: :model do
  self.use_transactional_tests = false

  it 'does not swallow a native MySQL deadlock while reading candidate history' do
    skip 'InnoDB-specific rollback behavior' unless AchievementSetting.connection.adapter_name.match?(/mysql/i)

    keys = 2.times.map { "SyntheticDeadlock#{SecureRandom.hex(8)}" }
    rows = keys.map { |key| AchievementSetting.create!(achievement_type: key, enabled: true, custom_points: 0) }
    barrier = [Queue.new, Queue.new]
    threads = rows.each_index.map do |index|
      Thread.new do
        AchievementSetting.connection_pool.with_connection do
          begin
            AchievementSetting.transaction do
              first = AchievementSetting.lock.find(rows[index].id)
              first.update!(custom_points: 1)
              barrier[index] << true
              barrier[1 - index].pop
              FirstAchievementOccurrence.candidate do
                AchievementSetting.lock.find(rows[1 - index].id)
                true
              end
              first.update!(custom_points: 2)
            end
            :committed
          rescue ActiveRecord::Deadlocked
            :rolled_back
          end
        end
      end
    end
    results = Timeout.timeout(30) { threads.map(&:value) }
    expect(results).to match_array(%i[committed rolled_back])
    expect(rows.map { |row| row.reload.custom_points }).to match_array([0, 2])
  ensure
    threads&.each { |thread| thread.join(5) }
    AchievementSetting.where(achievement_type: keys).delete_all if keys
  end
end
