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
    check 'project_enabled_module_names_time_tracking'
    check 'project_enabled_module_names_wiki'

    # Check all available tracker checkboxes (Redmine may not check them by default)
    all('input[name="project[tracker_ids][]"]').each { |cb| cb.set(true) }

    find('input[type="submit"][name="commit"]').click

    # Wait for the address first. Reading the text while the browser still
    # replaces the page can fail with an error that Capybara does not retry.
    expect(page).to have_current_path(%r{\A/projects/#{PROJECT_ID}})
    expect(page).to have_content(PROJECT_NAME)
    take_screenshot('02_project_created')
    puts "    Project created: #{PROJECT_NAME}"

    # ── Phase 3: Create First Issue (triggers achievement) ────────────────
    puts "\n  Phase 3: Create First Issue"

    visit "/projects/#{PROJECT_ID}/issues/new"
    fill_in 'issue_subject', with: 'My very first issue'
    find('input[type="submit"][name="commit"]').click

    # Redirected to issue show page; the committed event runs in ActiveJob
    expect(page).to have_current_path(%r{\A/issues/\d+})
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
      expect(toast_text).to include('Unlocked!')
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

    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 12
    loop do
      visit '/achievements'
      break if page.has_css?('.achievement_entry.unlocked h3', text: /\AHello World\z/, wait: 0)
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.25
    end
    expect(page).to have_css('.achievement_entry.unlocked h3', text: /\AHello World\z/, count: 1)

    expect(page).to have_content('Achievements')
    expect(page).to have_content('Hello World')
    expect(page).to have_css('.achievement_entry.unlocked')

    score = find('.score_value').text.to_i
    expect(score).to be > 0

    if ENV['E2E_VIEWPORT'] == 'narrow'
      expect(page.evaluate_script('window.matchMedia("(max-width: 480px)").matches')).to eq(true)
    end
    # The unlock timestamp belongs to the text column, not a third flex
    # column which would squeeze the title on narrow screens.
    layout = page.evaluate_script(<<~'JS')
      (() => {
        const root = document.documentElement;
        const cards = [...document.querySelectorAll('.achievement_entry')];
        const bounds = node => node.getBoundingClientRect();
        const contains = (outer, inner) =>
          inner.left >= outer.left - 1 && inner.right <= outer.right + 1 &&
          inner.top >= outer.top - 1 && inner.bottom <= outer.bottom + 1;
        return {
          horizontalOverflow: root.scrollWidth > root.clientWidth + 2,
          cards: cards.map(card => {
            const info = card.querySelector('.achievement_info');
            const icon = card.querySelector('.achievement_icon_wrap');
            const title = info.querySelector('h3');
            const dates = [...card.querySelectorAll('.date')];
            const unlocked = card.classList.contains('unlocked');
            const box = bounds(info);
            const date = dates[0];
            return {
              unlocked, dateCount: dates.length,
              dateInInfo: !date || (info.contains(date) && date.textContent.trim().length > 0 &&
                bounds(date).height > 0 && contains(box, bounds(date)) &&
                bounds(date).top >= bounds(title).bottom - 1),
              titleInInfo: contains(box, bounds(title)),
              infoInCard: contains(bounds(card), box),
              iconBeforeInfo: bounds(icon).right <= box.left + 1,
              infoWidth: box.width
            };
          })
        };
      })()
    JS
    expect(layout['horizontalOverflow']).to eq(false)
    expect(layout['cards'].any? { |card| card['unlocked'] }).to eq(true)
    expect(layout['cards'].any? { |card| !card['unlocked'] }).to eq(true)
    layout['cards'].each do |card|
      expect(card['dateCount']).to eq(card['unlocked'] ? 1 : 0)
      expect(card['dateInInfo'] && card['titleInInfo'] && card['infoInCard'] && card['iconBeforeInfo']).to eq(true), card.inspect
      expect(card['infoWidth']).to be >= 200, card.inspect
    end
    puts "    Minimum card text column: #{layout['cards'].map { |card| card['infoWidth'] }.min.round(1)}px"
    take_screenshot('05_achievements_dashboard')
    puts "    Dashboard OK — Hello World unlocked, score: #{score}"

    # Measure actual computed colors in Chrome, not just CSS literals.
    # The points badge uses a translucent background; compose its layers
    # over the real card background. Informational text must not be faded.
    within('.achievement_visibility_setting') do
      check 'public_profile'
      click_button 'Save'
    end
    expect(page).to have_css('.achievement_visibility_setting .hint a')
    contrast = page.evaluate_script(<<~'JS')
      (() => {
        const selectors = [
          '.achievement_entry.unlocked h3', '.achievement_entry.unlockable h3',
          '.achievement_entry.unlocked h4', '.achievement_entry.unlockable h4',
          '.achievement_entry.unlocked p', '.achievement_entry.unlockable p',
          '.achievement_entry.unlocked .date',
          '.achievement_entry.unlocked .achievement_points',
          '.achievement_entry.unlockable .achievement_points',
          '.achievement_entry.unlocked .achievement_tier',
          '.achievement_entry.unlockable .achievement_tier',
          '.achievement_entry.unlockable .tier_bronze',
          '.achievement_entry.unlockable .tier_silver',
          '.achievement_entry.unlockable .tier_gold',
          '.achievement_entry.unlocked .achievement_tag',
          '.achievement_entry.unlockable .achievement_tag',
          '.achievement_score_banner .score_label',
          '.achievement_score_banner .score_link a',
          '.achievement_visibility_setting .hint',
          '.achievement_visibility_setting .hint a'
        ];
        const parse = value => {
          const channels = value.match(/[\d.]+/g).map(Number);
          if (channels.length === 3) channels.push(1);
          return channels;
        };
        const over = (fg, bg) => fg.slice(0, 3).map((v, i) =>
          v * fg[3] + bg[i] * (1 - fg[3]));
        const luminance = rgb => rgb.slice(0, 3).map(value => {
          const s = value / 255;
          return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
        }).reduce((sum, value, i) => sum + value * [0.2126, 0.7152, 0.0722][i], 0);
        const ratio = (a, b) => (Math.max(luminance(a), luminance(b)) + 0.05) /
          (Math.min(luminance(a), luminance(b)) + 0.05);
        return selectors.map(selector => {
          const elements = [...document.querySelectorAll(selector)];
          let minimum = Infinity;
          let faded = false;
          for (const element of elements) {
            const layers = [];
            let foundOpaque = false;
            for (let node = element; node; node = node.parentElement) {
              const style = getComputedStyle(node);
              if (Number(style.opacity) !== 1) faded = true;
              if (foundOpaque) continue;
              const bg = parse(style.backgroundColor);
              layers.unshift(bg);
              foundOpaque = bg[3] === 1;
            }
            const background = layers.reduce((bg, layer) => over(layer, bg), [255, 255, 255]);
            const foreground = over(parse(getComputedStyle(element).color), background);
            minimum = Math.min(minimum, ratio(foreground, background));
          }
          return { selector, count: elements.length, minimum: Number.isFinite(minimum) ? minimum : null, faded };
        });
      })()
    JS
    contrast.each do |sample|
      expect(sample['count']).to be > 0, "Missing contrast fixture: #{sample['selector']}"
      expect(sample['faded']).to eq(false), "Faded information: #{sample['selector']}"
      expect(sample['minimum']).to be >= 4.5, "Low text contrast: #{sample['selector']} (#{sample['minimum']})"
    end
    puts "    Dashboard minimum measured contrast: #{contrast.map { |sample| sample['minimum'] }.min.round(2)}:1"
    take_screenshot('05a_dashboard_text_contrast')
    # Restore the disposable admin's default private profile before continuing.
    within('.achievement_visibility_setting') do
      uncheck 'public_profile'
      click_button 'Save'
    end
    expect(page).to have_no_css('.achievement_visibility_setting .hint')

    # ── Phase 6: Leaderboard ──────────────────────────────────────────────
    puts "\n  Phase 6: Leaderboard"

    visit '/achievements/leaderboard'

    expect(page).to have_content('Leaderboard')
    expect(page).to have_css('table.achievement_leaderboard tbody tr')

    admin_profile = find('table.achievement_leaderboard tbody tr a', text: 'Redmine Admin')[:href]
    admin_id = admin_profile.split('/').last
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
    expect(page).to have_css('tr[data-rule-source="builtin"]', count: 21)
    expect(page).to have_content('Built-in rule: issue.created')

    if ENV['E2E_VIEWPORT'] == 'narrow'
      expect(page).to have_css('#achievement-settings-scroll[tabindex="0"]')
      expect(page.evaluate_script(<<~JS)).to eq(true)
        (() => {
          const panel = document.getElementById('achievement-settings-scroll');
          const root = document.documentElement;
          if (panel.scrollWidth > panel.clientWidth + 2 || root.scrollWidth > root.clientWidth + 2) return false;
          const row = panel.querySelector('tbody tr');
          const cells = Array.from(row.querySelectorAll('td'));
          const controls = Array.from(row.querySelectorAll('input:not([type=hidden])'));
          return cells.every(cell => cell.dataset.label) &&
            cells.every((cell, i) => i === 0 || cell.getBoundingClientRect().top >= cells[i-1].getBoundingClientRect().bottom - 1) &&
            controls.every(control => control.getBoundingClientRect().right <= panel.getBoundingClientRect().right + 1);
        })()
      JS
    end
    take_screenshot('07_admin_achievements')
    puts "    Admin settings page lists all achievements"

    # Old awards that nothing defines, one with a very long type. They are
    # loaded after the server starts, so the first request can be too early.
    10.times do
      break if page.has_css?('#undefined-achievement-types', wait: 1)

      sleep 2
      visit '/admin/achievements'
    end
    expect(all('#undefined-achievement-types li').map(&:text))
      .to eq(['<b>OldMarkup</b>: 2', "OldPlugin#{'VeryLongAchievementName' * 5}: 1", 'OldShortAchievement: 1'])
    expect(page.evaluate_script(<<~JS)).to eq(true)
      (() => {
        const list = document.getElementById('undefined-achievement-types');
        const root = document.documentElement;
        list.scrollIntoView({block: 'center'});
        return list.scrollWidth <= list.clientWidth + 2 && root.scrollWidth <= root.clientWidth + 2;
      })()
    JS
    take_screenshot('07_undefined_achievement_types')

    # Definitions of another plugin: one active, one inactive.
    within('#inactive-achievement-definitions') do
      expect(page).to have_css('li', count: 1)
      expect(page).to have_css('li', text: "e2e_sample:former_reviewer: waiting for its plugin's database migration")
    end
    expect(page).to have_no_css('#inactive-achievement-definitions', text: 'careful_reviewer')
    contrast = page.evaluate_script(<<~JS)
      (() => {
        const style = getComputedStyle(document.getElementById('inactive-achievement-definitions'));
        const luminance = color => color.match(/\\d+/g).slice(0,3).map(Number).map(value => {
          const n = value / 255;
          return n <= .04045 ? n / 12.92 : ((n + .055) / 1.055) ** 2.4;
        }).reduce((sum, n, i) => sum + n * [.2126,.7152,.0722][i], 0);
        const values = [luminance(style.color), luminance(style.backgroundColor)].sort((a,b) => a-b);
        return (values[1]+.05)/(values[0]+.05);
      })()
    JS
    expect(contrast).to be >= 4.5
    puts "    Inactive-definition text contrast: #{contrast.round(2)}:1"
    expect(page).to have_no_css('table.list tbody tr', text: 'former_reviewer')
    active_row = find('table.list tbody tr', text: 'Careful Reviewer')
    expect(active_row).to have_css('.tier_silver')
    expect(active_row).to have_css('input[type="checkbox"]:checked')
    expect(all('table.list tbody tr').size).to eq(22)
    expect(page.evaluate_script('document.documentElement.scrollWidth <= document.documentElement.clientWidth + 2')).to eq(true)
    page.execute_script('arguments[0].scrollIntoView({block: "center"})', active_row)
    take_screenshot('07b_admin_active_plugin_definition')
    page.execute_script('window.scrollTo(0, 0)')

    # The server must reject a bad field even when client-side limits are bypassed.
    field = find('input[name="settings[CreateFirstIssueAchievement][custom_points]"]')
    draft_title = find('input[name="settings[FirstLoveAchievement][custom_title]"]')
    expect(draft_title[:maxlength]).to eq('255')
    draft_title.set('Unsaved draft')
    page.execute_script('arguments[0].value = "2147483648"; arguments[0].form.noValidate = true', field)
    find('input[type="submit"][name="commit"]').click
    expect(page).to have_css('.flash.error', text: /No settings were saved.*Hello World.*Points/)
    expect(page).to have_no_css('.flash.notice', text: /Successful update/)
    expect(page).to have_field('settings[CreateFirstIssueAchievement][custom_points]', with: '2147483648')
    expect(page).to have_css('input[name="settings[CreateFirstIssueAchievement][custom_points]"][aria-invalid="true"]')
    expect(page).to have_field('settings[FirstLoveAchievement][custom_title]', with: 'Unsaved draft')
    page.execute_script('window.scrollTo(0, 0)')
    take_screenshot('07c_invalid_settings')
    visit '/admin/achievements'
    expect(page).to have_field('settings[CreateFirstIssueAchievement][custom_points]', with: '')
    expect(page).to have_field('settings[FirstLoveAchievement][custom_title]', with: '')

    # Use the disposable installation's fresh actor and ensure issue creation
    # itself did not award the comment achievement.
    award = '.achievement_entry.unlocked h3'
    visit '/achievements'
    expect(page).to have_no_css(award, text: /\AVoice Heard\z/, wait: 0)

    visit "#{issue_path}/edit"
    fill_in 'issue_notes', with: 'One synthetic first comment'
    within('#issue-form') { click_button 'Submit' }
    expect(page).to have_current_path(issue_path, ignore_query: true)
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

    wait_for_award = lambda do |title, dashboard_path = '/achievements'|
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 12
      loop do
        visit dashboard_path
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

    # Use a genuine ordinary project member, with Redmine's default Developer
    # role. Sign out of admin before performing the member's wiki edit.
    puts "\n  Phase 13: Time entry owner"
    # In a fresh install default Redmine roles can be created after plugin
    # migrations. Explicitly grant the ordinary member the intended role
    # permission in the real administration UI, as a site administrator would.
    visit '/roles'
    click_link 'Developer', exact: true
    expect(page).to have_css('input[type=checkbox][value="view_achievements"]')
    find('input[type=checkbox][value="view_achievements"]').set(true)
    find('select[name="role[users_visibility]"] option[value="members_of_visible_projects"]').select_option
    click_button 'Save', exact: true
    expect(page).to have_current_path('/roles')
    editor_login = 'e2e_editor'
    editor_password = 'SyntheticEditor123!'
    visit '/users/new'
    fill_in 'user_login', with: editor_login
    fill_in 'user_firstname', with: 'E2E'
    fill_in 'user_lastname', with: 'Editor'
    fill_in 'user_mail', with: 'e2e-editor@example.invalid'
    fill_in 'user_password', with: editor_password
    fill_in 'user_password_confirmation', with: editor_password
    uncheck 'user_must_change_passwd'
    within('form#new_user') { click_button 'Create', exact: true }
    expect(page).to have_current_path(%r{\A/users/\d+/edit\z})
    editor_id = page.current_path.split('/')[2]
    editor_profile = "/achievements/#{editor_id}"

    visit "/projects/#{PROJECT_ID}/settings?tab=members"
    click_link 'New member'
    within('#ajax-modal') do
      find("#principals input[name='membership[user_ids][]'][value='#{editor_id}']").set(true)
      find('.roles-selection label', text: /\ADeveloper\z/).find('input').set(true)
      find('#member-add-submit').click
    end
    expect(page).to have_css("table.members tr.member td.name a[href='/users/#{editor_id}']")
    expect(page).to have_css('table.members td.roles', text: 'Developer')

    time_title = /\ATime Keeper\z/
    wiki_title = /\AKnowledge Keeper\z/
    visit editor_profile
    expect(page).to have_content('Knowledge Keeper')
    expect(page).to have_no_css(award, text: time_title, wait: 0)
    expect(page).to have_no_css(award, text: wiki_title, wait: 0)
    visit '/achievements'
    expect(page).to have_no_css(award, text: time_title, wait: 0)
    expect(page).to have_no_css(award, text: wiki_title, wait: 0)

    visit "/projects/#{PROJECT_ID}/time_entries/new"
    find("#time_entry_user_id option[value='#{editor_id}']").select_option
    fill_in 'time_entry_hours', with: '1.25'
    fill_in 'time_entry_comments', with: 'Synthetic time for project member'
    select 'Development', from: 'time_entry_activity_id'
    within('form#new_time_entry') { click_button 'Create', exact: true }
    expect(page).to have_current_path("/projects/#{PROJECT_ID}/time_entries")
    within(find('table.time-entries tr.time-entry', text: 'Synthetic time for project member')) do
      expect(page).to have_css("td.user a[href='/users/#{editor_id}']")
    end
    take_screenshot('13_time_logged_for_member')
    wait_for_award.call(time_title, editor_profile)
    visit editor_profile
    expect(page).to have_css(award, text: time_title, count: 1, wait: 0)
    expect(page).to have_no_css(award, text: wiki_title, wait: 0)
    take_screenshot('14_member_time_award')
    visit '/achievements'
    expect(page).to have_no_css(award, text: time_title, wait: 0)

    puts "\n  Phase 14: Wiki creation and edit by different actors"
    wiki_path = "/projects/#{PROJECT_ID}/wiki/E2E_Achievement_Wiki"
    visit "#{wiki_path}/edit"
    fill_in 'content_text', with: 'Synthetic original wiki content'
    fill_in 'content_comments', with: 'Initial wiki revision'
    within('#wiki_form') { click_button 'Save' }
    expect(page).to have_css('.wiki-page', text: 'Synthetic original wiki content')
    take_screenshot('15_wiki_created')
    wait_for_award.call(wiki_title)

    visit editor_profile
    expect(page).to have_no_css(award, text: wiki_title, wait: 0)
    # Use Redmine's regular logout form so the remote standalone browser
    # needs only one session, including on mobile. Wait for the signed-out
    # page before issuing a new login request.
    visit '/logout'
    click_button 'Sign out'
    expect(page).to have_link('Sign in', visible: :all)
    login_as(editor_login, editor_password)
    expect(page).to have_link('Sign out', visible: :all)
    visit "#{wiki_path}/edit"
    fill_in 'content_text', with: 'Synthetic wiki content revised by member'
    fill_in 'content_comments', with: 'Member wiki revision'
    within('#wiki_form') { click_button 'Save' }
    expect(page).to have_css('.wiki-page', text: 'Synthetic wiki content revised by member')
    take_screenshot('16_wiki_edited_by_member')
    visit '/logout'
    click_button 'Sign out'
    expect(page).to have_link('Sign in', visible: :all)
    login_as(ADMIN_USER, NEW_ADMIN_PASS)
    expect(page).to have_link('Sign out', visible: :all)

    # A persisted revision plus the recipient profile proves the edit was
    # attributed to the actual editor, rather than the original author.
    visit "#{wiki_path}/history"
    expect(page).to have_css('table.wiki-page-versions tr.wiki-page-version', count: 2)
    within(find('tr.wiki-page-version', text: 'Member wiki revision')) do
      expect(page).to have_css("td.author a[href='/users/#{editor_id}']")
    end
    within(find('tr.wiki-page-version', text: 'Initial wiki revision')) do
      expect(page).to have_css('td.author a[href^="/users/"]')
      expect(page).to have_no_css("td.author a[href='/users/#{editor_id}']")
    end
    take_screenshot('17_wiki_revision_history')
    wait_for_award.call(wiki_title, editor_profile)
    visit editor_profile
    expect(page).to have_css(award, text: time_title, count: 1, wait: 0)
    expect(page).to have_css(award, text: wiki_title, count: 1, wait: 0)
    take_screenshot('18_member_time_and_wiki_awards')
    visit '/achievements'
    expect(page).to have_no_css(award, text: time_title, wait: 0)
    expect(page).to have_css(award, text: wiki_title, count: 1, wait: 0)

    puts "\n  Phase 15: administrator-defined achievement rule"
    custom_title = 'Sustained Contributor'
    visit '/admin/achievements'
    click_link 'Custom achievements'
    click_link 'New custom achievement'
    expect(page).to have_css('#custom-rule-editor .custom-rule-node')
    fill_in 'custom_achievement_rule_title', with: custom_title
    fill_in 'custom_achievement_rule_description', with: 'Write two substantial comments.'
    fill_in 'custom_achievement_rule_quote', with: 'Every detail matters.'
    fill_in 'custom_achievement_rule_points', with: '37'
    select 'journal.created', from: 'custom_achievement_rule_event_name'
    fill_in 'custom_achievement_rule_target_count', with: '2'
    within('#custom-rule-editor') do
      find('.custom-rule-node > .custom-rule-field select', match: :first).select('All conditions (AND)')
      children = all('.custom-rule-children > .custom-rule-node', count: 2)
      children[0].find('.custom-rule-field select', match: :first).select('Compare a field')
      within(all('.custom-rule-children > .custom-rule-node', count: 2)[0]) { select 'notes_present', from: 'Field' }
      within(all('.custom-rule-children > .custom-rule-node', count: 2)[0]) { select 'True', from: 'Value' }
      all('.custom-rule-children > .custom-rule-node', count: 2)[1].find('.custom-rule-field select', match: :first).select('Compare a field')
      within(all('.custom-rule-children > .custom-rule-node', count: 2)[1]) { select 'notes_length', from: 'Field' }
      within(all('.custom-rule-children > .custom-rule-node', count: 2)[1]) do
        select '≥', from: 'Operator'
        fill_in 'Value', with: '20'
      end
    end
    check 'custom_achievement_rule_enabled'
    expect(page).to have_button('Save', disabled: false)
    page.evaluate_script('window.scrollTo(0, 0)')
    take_screenshot('19a_custom_rule_details')
    # Capture the actual scrollable editor and check for viewport overflow.
    page.evaluate_script('document.getElementById("custom-rule-editor").scrollIntoView({block:"start"})')
    expect(page.evaluate_script('document.documentElement.scrollWidth <= document.documentElement.clientWidth + 2')).to eq(true)
    take_screenshot('19_custom_rule_builder')
    click_button 'Save'
    expect(page).to have_current_path(%r{\A/admin/custom_achievements/\d+/edit\z})
    rule_path = page.current_path
    expect(page).to have_field('custom_achievement_rule_title', with: custom_title)
    expect(page).to have_select('custom_achievement_rule_event_name', selected: 'journal.created', disabled: true)
    expect(page).to have_field('custom_achievement_rule_target_count', with: '2', disabled: true)
    visit '/admin/custom_achievements'
    expect(page).to have_content(custom_title)
    click_link custom_title
    expect(page).to have_current_path(rule_path)
    expect(page).to have_css('.custom-rule-children .custom-rule-node', count: 2)
    expect(page).to have_select('Value', selected: 'True', disabled: true)
    expect(page).to have_field('Value', with: '20', disabled: true)
    expect(page).to have_checked_field('custom_achievement_rule_enabled')
    expect(page).to have_no_button('Add condition')
    expect(page).to have_no_button('Remove condition')
    expect(page.evaluate_script(<<~JS)).to eq(true)
      (() => {
        const control = document.querySelector('#custom-rule-editor select:disabled');
        return control && getComputedStyle(control).color === 'rgb(53, 66, 74)' &&
          document.documentElement.scrollWidth <= document.documentElement.clientWidth + 2;
      })()
    JS
    page.evaluate_script('window.scrollTo(0, 0)')
    take_screenshot('20a_custom_rule_saved_details')
    page.evaluate_script('document.getElementById("custom-rule-editor").scrollIntoView({block:"start"})')
    take_screenshot('20_custom_rule_reopened')

    # Ordinary user receives the rule in the dashboard, never the admin UI.
    visit '/logout'
    click_button 'Sign out'
    expect(page).to have_link('Sign in', visible: :all)
    login_as(editor_login, editor_password)
    expect(page).to have_link('Sign out', visible: :all)
    visit '/admin/custom_achievements'
    expect(page).to have_no_css('#custom-rule-form')
    expect(page).to have_no_link('New custom achievement')
    visit '/achievements'
    expect(page).to have_css('.achievement_entry.unlockable h3', text: custom_title, count: 1)
    before_score = find('.score_value').text.to_i
    comment = lambda do |notes|
      visit "#{issue_path}/edit"
      fill_in 'issue_notes', with: notes
      within('#issue-form') { click_button 'Submit' }
      expect(page).to have_current_path(issue_path, ignore_query: true)
      expect(page).to have_content(notes)
    end
    progress = lambda do |expected|
      limit = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 12
      loop do
        visit '/achievements'
        break if page.has_css?('.achievement_entry.unlockable', text: custom_title, wait: 0) &&
          page.find('.achievement_entry.unlockable', text: custom_title).has_css?('.achievement_progress_text', text: expected, wait: 0)
        break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= limit
        sleep 0.25
      end
      within(find('.achievement_entry.unlockable', text: custom_title)) do
        expect(page).to have_css('.achievement_progress_text', text: expected)
      end
    end
    comment.call('Short')
    wait_for_award.call(/\AVoice Heard\z/)
    progress.call('0/2')
    comment.call('First substantial synthetic comment.')
    progress.call('1/2')
    page.execute_script('arguments[0].scrollIntoView({block:"center"})', find('.achievement_entry.unlockable', text: custom_title))
    take_screenshot('21_custom_rule_progress')
    comment.call('Second substantial synthetic comment.')
    wait_for_award.call(custom_title)
    visit '/achievements'
    expect(page).to have_css(award, text: custom_title, count: 1)
    within(find('.achievement_entry.unlocked', text: custom_title)) do
      expect(page).to have_css('.achievement_points', text: '37')
    end
    expect(find('.score_value').text.to_i).to be >= before_score + 37
    take_screenshot('22a_score_after_custom_award')
    page.execute_script('arguments[0].scrollIntoView({block:"center"})', find('.achievement_entry.unlocked', text: custom_title))
    take_screenshot('22_custom_rule_unlocked')
    visit "/users/#{editor_id}"
    expect(page).to have_css('.achievement_profile_list', text: custom_title)
    take_screenshot('23_custom_rule_profile')

    puts "\n  Phase 16: leaderboard for an ordinary project member"
    visit '/achievements/leaderboard'
    within('table.achievement_leaderboard tbody') do
      expect(page).to have_no_css('tr', text: 'Redmine Admin')
      expect(page).to have_link('E2E Editor', href: editor_profile)
    end
    take_screenshot('24_member_leaderboard_outside_visibility')

    # Change only a synthetic project membership via the actual Redmine UI.
    # The admin becomes visible to the restricted Developer, without
    # changing the admin's previously restored private achievement profile.
    visit '/logout'
    click_button 'Sign out'
    expect(page).to have_link('Sign in', visible: :all)
    login_as(ADMIN_USER, NEW_ADMIN_PASS)
    expect(page).to have_link('Sign out', visible: :all)
    visit "/projects/#{PROJECT_ID}/settings?tab=members"
    click_link 'New member'
    within('#ajax-modal') do
      find("#principals input[name='membership[user_ids][]'][value='#{admin_id}']").set(true)
      find('.roles-selection label', text: /\ADeveloper\z/).find('input').set(true)
      find('#member-add-submit').click
    end
    expect(page).to have_css("table.members tr.member td.name a[href='/users/#{admin_id}']")
    visit '/logout'
    click_button 'Sign out'
    expect(page).to have_link('Sign in', visible: :all)
    login_as(editor_login, editor_password)
    expect(page).to have_link('Sign out', visible: :all)
    visit '/achievements/leaderboard'
    within('table.achievement_leaderboard tbody') do
      # A member can now see the visible aggregate rank, not the profile link.
      within(find('tr', text: 'Redmine Admin')) do
        expect(page).to have_no_link('Redmine Admin')
        expect(page).to have_css('td.score')
        expect(page).to have_css('td.count')
      end
      within(find('tr', text: 'E2E Editor')) do
        expect(page).to have_link('E2E Editor', href: editor_profile)
      end
    end
    expect(page.evaluate_script('document.documentElement.scrollWidth <= document.documentElement.clientWidth + 2')).to eq(true)
    take_screenshot('25_member_leaderboard_private_profile')

    puts "\n  Phase 17: live committed notification to an already-open member page"
    live_title = 'Live: R&D Ready!'
    fallback_title = 'Recovered notification'
    member_path = page.current_path
    page.execute_script('window.pervokaSamePageProof = "member-page-stays-open"')
    create_notice_rule = lambda do |title|
      visit '/admin/custom_achievements/new'
      fill_in 'custom_achievement_rule_title', with: title
      fill_in 'custom_achievement_rule_description', with: 'Synthetic notification acceptance'
      select 'time_entry.created', from: 'custom_achievement_rule_event_name'
      fill_in 'custom_achievement_rule_target_count', with: '1'
      check 'custom_achievement_rule_enabled'
      expect(page).to have_button('Save', disabled: false)
      click_button 'Save'
      expect(page).to have_current_path(%r{\A/admin/custom_achievements/\d+/edit\z})
      expect(page).to have_field('custom_achievement_rule_title', with: title)
    end
    award_member_time = lambda do |note|
      visit "/projects/#{PROJECT_ID}/time_entries/new"
      find("#time_entry_user_id option[value='#{editor_id}']").select_option
      fill_in 'time_entry_hours', with: '0.25'
      fill_in 'time_entry_comments', with: note
      select 'Development', from: 'time_entry_activity_id'
      within('form#new_time_entry') { click_button 'Create', exact: true }
      expect(page).to have_current_path("/projects/#{PROJECT_ID}/time_entries")
      expect(page).to have_content(note)
    end
    begin
      Capybara.using_session(:notification_admin) do
        login_as(ADMIN_USER, NEW_ADMIN_PASS)
        expect(page).to have_link('Sign out', visible: :all)
        create_notice_rule.call(live_title)
        award_member_time.call('Synthetic live notification')
        expect(page).to have_no_css('.achievement_toast_text', text: live_title, wait: 0)
      end
      expect(page).to have_css('.achievement_toast.show .achievement_toast_text', text: live_title, wait: 40)
      expect(page.current_path).to eq(member_path)
      expect(page.evaluate_script('window.pervokaSamePageProof')).to eq('member-page-stays-open')
      take_screenshot('26_live_notification_same_page')
      Capybara.using_session(:notification_admin) do
        sleep 3.2
        expect(page).to have_no_css('.achievement_toast_text', text: live_title, wait: 0)
        take_screenshot('27_other_user_no_notification')
      end
      expect(page).to have_no_css('.achievement_toast_text', text: live_title, wait: 10)
      # A new tab from the same browser session must not redisplay after ACK.
      second_tab = window_opened_by { page.execute_script('window.open(arguments[0], "_blank")', member_path) }
      within_window(second_tab) do
        expect(page).to have_css('table.achievement_leaderboard')
        sleep 3.2
        expect(page).to have_no_css('.achievement_toast_text', text: live_title, wait: 0)
        take_screenshot('28_same_user_new_tab_no_duplicate')
      end
      second_tab.close

      puts "\n  Phase 18: a winning response is lost; later page-load fallback recovers it"
      # Drop a genuine successful claim response after it reached the
      # database, then block further foreground claims on this page.
      page.execute_script(<<~JS)
        (() => {
          const realFetch = window.fetch.bind(window);
          window.fetch = async (url, options) => {
            const isClaim = new URL(url, window.location.href).pathname.endsWith('/achievements/notifications/claim');
            if (isClaim && window.pervokaLostClaim) throw new Error('synthetic network outage');
            const response = await realFetch(url, options);
            if (isClaim && response.ok) {
              const packet = await response.clone().json();
              if (packet.notifications.some(n => n.message.includes('Recovered notification'))) {
                window.pervokaLostClaim = true;
                throw new Error('synthetic dropped claim response');
              }
            }
            return response;
          };
        })();
      JS
      Capybara.using_session(:notification_admin) do
        create_notice_rule.call(fallback_title)
        award_member_time.call('Synthetic fallback notification')
        expect(page).to have_no_css('.achievement_toast_text', text: fallback_title, wait: 0)
      end
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 40
      until page.evaluate_script('Boolean(window.pervokaLostClaim)')
        raise 'Expected a successful claim response to be dropped' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        sleep 0.25
      end
      expect(page).to have_no_css('.achievement_toast_text', text: fallback_title, wait: 0)
      # The 30-second lease must expire; no receipt was sent.
      sleep 31
      visit member_path
      expect(page).to have_css('#achievement-toast-container[data-initial-token]:not([data-initial-token=""])')
      expect(page).to have_css('.achievement_toast.show .achievement_toast_text', text: fallback_title)
      take_screenshot('29_notification_reload_recovered')
      expect(page).to have_no_css('.achievement_toast_text', text: fallback_title, wait: 10)
      visit member_path
      sleep 3.2
      expect(page).to have_no_css('.achievement_toast_text', text: fallback_title, wait: 0)

      puts "\n  Phase 19: an old tab cannot disrupt a renewed browser session"
      # Two windows in the SAME Chrome session share authentication cookies,
      # but each retains the authenticity token in its own document.
      page.execute_script('window.pervokaOldDocument = true')
      old_token = page.evaluate_script(%q{document.querySelector('meta[name="csrf-token"]').content})
      stale_post = lambda do |action|
        page.evaluate_async_script(<<~JS, action, old_token)
          const action = arguments[0], csrf = arguments[1];
          const done = arguments[arguments.length - 1];
          const cfg = document.getElementById('achievement-toast-container').dataset;
          const body = {expected_user_id: cfg.userId};
          if (action === 'ack') body.token = '00000000-0000-0000-0000-000000000000';
          fetch(action === 'ack' ? cfg.ackUrl : cfg.claimUrl, {
            method: 'POST', credentials: 'same-origin', cache: 'no-store',
            headers: {'Content-Type':'application/json', 'Accept':'application/json', 'X-CSRF-Token':csrf},
            body: JSON.stringify(body)
          }).then(response => done(response.status)).catch(() => done(0));
        JS
      end
      relogin_tab = window_opened_by { page.execute_script('window.open(arguments[0], "_blank")', member_path) }
      begin
        within_window(relogin_tab) do
          expect(page).to have_link('Sign out', visible: :all)
          visit '/logout'
          click_button 'Sign out'
          expect(page).to have_link('Sign in', visible: :all)
          login_as(editor_login, editor_password)
          expect(page).to have_link('Sign out', visible: :all)
          visit member_path
          expect(page).to have_css("#achievement-toast-container[data-user-id='#{editor_id}']")
        end
        expect(page.evaluate_script('window.pervokaOldDocument')).to eq(true)
        expect(stale_post.call('claim')).to eq(422)
        expect(stale_post.call('ack')).to eq(422)
        within_window(relogin_tab) do
          # A fresh protected navigation establishes that server-side
          # authentication survived; the existing HTML alone cannot prove it.
          visit member_path
          expect(page).to have_link('Sign out', visible: :all)
          expect(page).to have_css("#achievement-toast-container[data-user-id='#{editor_id}']")
          take_screenshot('32_reauthenticated_tab_still_signed_in')
          visit '/logout'
          click_button 'Sign out'
          expect(page).to have_link('Sign in', visible: :all)
          visit '/login'
          expect(page).to have_field('username')
        end
        # Reject the old tab again while the sibling holds an already
        # rendered login form. Submit that form without refreshing it.
        expect(stale_post.call('claim')).to eq(422)
        expect(stale_post.call('ack')).to eq(422)
        within_window(relogin_tab) do
          fill_in 'username', with: editor_login
          fill_in 'password', with: editor_password
          find('input[name="login"]').click
          expect(page).to have_link('Sign out', visible: :all)
          visit member_path
          expect(page).to have_css("#achievement-toast-container[data-user-id='#{editor_id}']")
          take_screenshot('33_login_form_remained_usable')
        end
      ensure
        relogin_tab.close
      end
      visit member_path
      expect(page).to have_link('Sign out', visible: :all)

      puts "\n  Phase 20: administrator can disable live polling while preserving page-load delivery"
      disabled_title = 'Page-load notification only'
      Capybara.using_session(:notification_admin) do
        visit '/settings/plugin/pervoka_achievement'
        if page.has_field?('sudo_password', wait: 1)
          fill_in 'sudo_password', with: NEW_ADMIN_PASS
          click_button 'Submit'
        end
        expect(page).to have_select('settings_notification_poll_interval', selected: '3 seconds')
        select 'Page load only (disable polling)', from: 'settings_notification_poll_interval'
        click_button 'Apply'
        # Only the next page has the notice; the old one already shows the new choice.
        expect(page).to have_css('#flash_notice')
        expect(page).to have_select('settings_notification_poll_interval', selected: 'Page load only (disable polling)')
        take_screenshot('30_notification_admin_settings')
        create_notice_rule.call(disabled_title)
        award_member_time.call('Synthetic page-load-only notification')
      end
      # This already-open page must not receive the new award, including
      # a stale page issuing an explicit claim after the setting changed.
      status = page.evaluate_async_script(<<~JS)
        const done = arguments[arguments.length - 1];
        const cfg = document.getElementById('achievement-toast-container').dataset;
        fetch(cfg.claimUrl, {
          method: 'POST', credentials: 'same-origin',
          headers: {'Content-Type':'application/json', 'Accept':'application/json',
            'X-CSRF-Token':document.querySelector('meta[name="csrf-token"]').content},
          body: JSON.stringify({expected_user_id: cfg.userId})
        }).then(response => done(response.status)).catch(() => done(0));
      JS
      expect(status).to eq(403)
      expect(page).to have_no_css('.achievement_toast_text', text: disabled_title, wait: 0)
      visit member_path
      expect(page).to have_css('#achievement-toast-container[data-poll-interval="0"]')
      expect(page).to have_css('.achievement_toast.show .achievement_toast_text', text: disabled_title)
      take_screenshot('31_page_load_only_notification')
      expect(page).to have_no_css('.achievement_toast_text', text: disabled_title, wait: 10)
      visit member_path
      expect(page).to have_no_css('.achievement_toast_text', text: disabled_title, wait: 0)
    ensure
      Capybara.using_session(:notification_admin) { page.driver.quit }
    end

    puts "\n  All phases passed"
  end
end
