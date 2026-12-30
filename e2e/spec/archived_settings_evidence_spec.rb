require_relative 'e2e_helper'

RSpec.describe 'Archived settings evidence', type: :feature do
  it 'shows read-only historical counts and safe text at the requested viewport' do
    login_as('admin', 'admin')
    if page.has_field?('new_password', wait: 3)
      fill_in 'password', with: 'admin'
      fill_in 'new_password', with: 'Admin12345!'
      fill_in 'new_password_confirmation', with: 'Admin12345!'
      find('input[type="submit"]').click
    end
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 30
    loop do
      visit '/admin/achievements'
      break if page.has_css?('#undefined-achievement-types', wait: 0)
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.5
    end
    expect(page).to have_css('#undefined-achievement-types')
    within('#undefined-achievement-types') do
      expect(page).to have_css('li', count: 5)
      expect(page).to have_content('(no type): 2')
      expect(page).to have_content('Achievement: 1')
      expect(page).to have_content('RetiredAchievement: 2')
      expect(page).to have_content('<b>literal</b>: 1')
      expect(page).to have_no_css('li b')
    end
    expect(page).to have_no_css('input[name^="settings[RetiredAchievement]"]')
    page.execute_script("document.activeElement.blur(); document.getElementById('undefined-achievement-types').scrollIntoView({block: 'center'});")
    sleep 0.3
    take_screenshot('07c_archived_type_inventory')
    dimensions = page.evaluate_script(<<~JS)
      (() => { const root = document.documentElement, list = document.getElementById('undefined-achievement-types'); return {viewport: root.clientWidth, document: root.scrollWidth, list: list.clientWidth, listScroll: list.scrollWidth}; })()
    JS
    puts "    Archived settings dimensions: #{dimensions.inspect}"
    expect(dimensions['document']).to be <= dimensions['viewport'] + 2
    expect(dimensions['listScroll']).to be <= dimensions['list'] + 2
  end
end
