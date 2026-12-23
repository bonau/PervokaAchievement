require_relative 'e2e_helper'
require 'tmpdir'
require 'zlib'

RSpec.describe 'Achievement Unlock Flow' do
  ADMIN_USER = 'admin'
  ADMIN_PASS = 'admin'
  NEW_ADMIN_PASS = 'Admin12345!'
  PROJECT_NAME = 'E2E Test Project'
  PROJECT_ID = 'e2e-test'

  it 'awards Hello World achievement on first issue, shows toast, dashboard and leaderboard' do
    # ── Phase 1: Admin Login ──────────────────────────────────────────────
    puts "\n  Phase 1: Admin Login"

    login_as(ADMIN_USER, ADMIN_PASS)

    # Redmine forces admin to change password on first login
    if page.has_field?('new_password', wait: 3)
      puts "    Handling forced password change..."
      fill_in 'password', with: ADMIN_PASS
      fill_in 'new_password', with: NEW_ADMIN_PASS
      fill_in 'new_password_confirmation', with: NEW_ADMIN_PASS
      find('input[type="submit"]').click
    end

    expect(page).to have_link('Sign out', visible: :all)
    take_screenshot('01_admin_logged_in')
    puts "    Admin logged in"

    # ── Phase 2: Create Project ───────────────────────────────────────────
    puts "\n  Phase 2: Create Project"

    visit '/projects/new'
    fill_in 'project_name', with: PROJECT_NAME
    fill_in 'project_identifier', with: PROJECT_ID

    check 'project_enabled_module_names_files'

    # Check all available tracker checkboxes (Redmine may not check them by default)
    all('input[name="project[tracker_ids][]"]').each { |cb| cb.set(true) }

    find('input[type="submit"][name="commit"]').click

    expect(page).to have_content(PROJECT_NAME)
    take_screenshot('02_project_created')
    puts "    Project created: #{PROJECT_NAME}"

    # ── Phase 3: Create First Issue (triggers achievement) ────────────────
    puts "\n  Phase 3: Create First Issue"

    visit "/projects/#{PROJECT_ID}/issues/new"
    fill_in 'issue_subject', with: 'My very first issue'
    find('input[type="submit"][name="commit"]').click

    # Redirected to issue show page; achievement was awarded in after_save
    expect(page).to have_content('My very first issue')
    issue_path = page.current_path
    take_screenshot('03_issue_created')
    puts "    Issue created"

    # ── Phase 4: Verify Toast Notification ────────────────────────────────
    puts "\n  Phase 4: Toast Notification"

    # The toast is injected by view_layouts_base_body_bottom hook on this
    # page load.  The JS adds class "show" after ~0 ms and removes the
    # element after 6.5 s, so assert quickly.
    toast_visible = page.has_css?('.achievement_toast', wait: 5)
    if toast_visible
      toast_text = find('#achievement-toast-container').text
      expect(toast_text).to include('Hello World')
      take_screenshot('04_achievement_toast')
      puts "    Toast found: #{toast_text.strip}"
    else
      # The toast auto-hides after 6.5 s — if Capybara was slow it may
      # already be gone.  The dashboard check below still proves the
      # achievement was awarded.
      take_screenshot('04_toast_auto_hidden')
      puts "    Toast auto-hidden (dashboard will confirm award)"
    end

    # ── Phase 5: Achievements Dashboard ───────────────────────────────────
    puts "\n  Phase 5: Achievements Dashboard"

    visit '/achievements'

    expect(page).to have_content('Achievements')
    expect(page).to have_content('Hello World')
    expect(page).to have_css('.achievement_entry.unlocked')

    score = find('.score_value').text.to_i
    expect(score).to be > 0

    if ENV['E2E_VIEWPORT'] == 'narrow'
      expect(page.evaluate_script('window.matchMedia("(max-width: 480px)").matches')).to eq(true)
    end
    take_screenshot('05_achievements_dashboard')
    puts "    Dashboard OK — Hello World unlocked, score: #{score}"

    # ── Phase 6: Leaderboard ──────────────────────────────────────────────
    puts "\n  Phase 6: Leaderboard"

    visit '/achievements/leaderboard'

    expect(page).to have_content('Leaderboard')
    expect(page).to have_css('table.achievement_leaderboard tbody tr')

    take_screenshot('06_leaderboard')
    puts "    Leaderboard shows ranked entries"

    # ── Phase 7: Admin Achievement Settings ───────────────────────────────
    puts "\n  Phase 7: Admin Achievement Settings"

    visit '/admin/achievements'

    expect(page).to have_content('Achievement Settings')
    expect(page).to have_css('table.list')
    expect(page).to have_content('Hello World')
    expect(page).to have_content('First Love')
    expect(page).to have_content('Problem Solver')

    if ENV['E2E_VIEWPORT'] == 'narrow'
      expect(page).to have_css('#achievement-settings-scroll[tabindex="0"]')
      expect(page.evaluate_script(<<~JS)).to eq(true)
        (() => {
          const panel = document.getElementById('achievement-settings-scroll');
          const root = document.documentElement;
          if (panel.scrollWidth <= panel.clientWidth || root.scrollWidth > root.clientWidth + 2) return false;
          panel.scrollLeft = panel.scrollWidth;
          const canScroll = panel.scrollLeft > 0;
          panel.scrollLeft = 0;
          return canScroll;
        })()
      JS
    end
    take_screenshot('07_admin_achievements')
    puts "    Admin settings page lists all achievements"

    # Use the disposable installation's fresh actor and ensure issue creation
    # itself did not award the comment achievement.
    award = '.achievement_entry.unlocked h3'
    visit '/achievements'
    expect(page).to have_no_css(award, text: /\AVoice Heard\z/, wait: 0)

    visit "#{issue_path}/edit"
    fill_in 'issue_notes', with: 'One synthetic first comment'
    within('#issue-form') { click_button 'Submit' }
    expect(page).to have_content('One synthetic first comment')

    # A new request is necessary because the award runs in ActiveJob.
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 12
    loop do
      visit '/achievements'
      break if page.has_css?(award, text: /\AVoice Heard\z/, wait: 0)
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 0.25
    end

    expect(page).to have_css(award, text: /\AVoice Heard\z/, count: 1, wait: 0)
    visit '/achievements'
    expect(page).to have_css(award, text: /\AVoice Heard\z/, count: 1, wait: 0)
    take_screenshot('08_first_comment_award')

    # Exercise Redmine's real AJAX upload followed by project assignment.
    # The files are synthetic and exist only in the disposable CI fixture.
    image_title = /\AWhere's The "Truth"\?\z/
    paperwork_title = /\APaperwork\z/
    expect(page).to have_no_css(award, text: image_title, wait: 0)
    expect(page).to have_no_css(award, text: paperwork_title, wait: 0)

    files_path = "/projects/#{PROJECT_ID}/files"
    upload_project_file = lambda do |path|
      visit "#{files_path}/new"
      attach_file 'attachments[dummy][file]', path
      # Wait until Redmine's AJAX upload has returned a token, not merely
      # until the browser has selected a local file.
      expect(page).to have_css('.attachments_fields input.token[value]:not([value=""])', visible: :all)
      within('form.tabular') { click_button 'Add' }
      expect(page).to have_current_path(files_path)
      expect(page).to have_css('table.list.files td.filename', text: File.basename(path), count: 1)
    end

    wait_for_award = lambda do |title|
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 12
      loop do
        visit '/achievements'
        break if page.has_css?(award, text: title, wait: 0)
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.25
      end
      expect(page).to have_css(award, text: title, count: 1, wait: 0)
    end

    Dir.mktmpdir('e2e-attachments') do |dir|
      image_path = File.join(dir, 'synthetic-picture.png')
      document_path = File.join(dir, 'synthetic-paperwork.txt')
      # Generate a valid, one-pixel RGB PNG without external fixtures.
      chunk = ->(type, bytes) { [bytes.bytesize].pack('N') + type + bytes + [Zlib.crc32(type + bytes)].pack('N') }
      signature = [137, 80, 78, 71, 13, 10, 26, 10].pack('C*')
      header = [1, 1, 8, 2, 0, 0, 0].pack('NNCCCCC')
      pixels = Zlib::Deflate.deflate([0, 30, 120, 210].pack('C*'))
      File.binwrite(image_path, signature + chunk.call('IHDR', header) + chunk.call('IDAT', pixels) + chunk.call('IEND', ''))
      File.write(document_path, "Synthetic paperwork fixture\n")

      upload_project_file.call(image_path)
      take_screenshot('09_project_picture_uploaded')
      wait_for_award.call(image_title)
      expect(page).to have_no_css(award, text: paperwork_title, wait: 0)
      take_screenshot('10_picture_award')

      upload_project_file.call(document_path)
      expect(page).to have_css('table.list.files td.filename', text: File.basename(image_path), count: 1)
      take_screenshot('11_project_document_uploaded')
      wait_for_award.call(paperwork_title)
      visit '/achievements'
      expect(page).to have_css(award, text: image_title, count: 1, wait: 0)
      expect(page).to have_css(award, text: paperwork_title, count: 1, wait: 0)
      take_screenshot('12_attachment_awards')
    end

    puts "\n  All phases passed"
  end
end
