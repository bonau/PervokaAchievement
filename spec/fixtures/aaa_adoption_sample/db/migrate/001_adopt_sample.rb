class AdoptSample < ActiveRecord::Migration[6.1]
  def up
    PervokaAchievement::Api.adopt_type!('aaa_adoption_sample:first', 'AdoptionSampleAchievement')
  end

  def down; end
end
