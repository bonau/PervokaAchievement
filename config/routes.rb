# Plugin's routes
# See: http://guides.rubyonrails.org/routing.html

get 'achievements', :to => 'achievements#index'
get 'achievements/leaderboard', :to => 'achievements#leaderboard', :as => 'achievement_leaderboard'
get 'achievements/:id', :to => 'achievements#show', :as => 'user_achievements'
patch 'achievements/visibility', :to => 'achievements#update_visibility', :as => 'achievement_visibility'

scope '/admin' do
  resources :custom_achievements, controller: 'admin_custom_achievements', as: 'admin_custom_achievements', only: [:index, :new, :create, :edit, :update]
  get   'achievements',             :to => 'admin_achievements#index',       :as => 'admin_achievements'
  patch 'achievements/bulk_update', :to => 'admin_achievements#bulk_update', :as => 'bulk_update_admin_achievements'
end
