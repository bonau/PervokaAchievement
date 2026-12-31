"""Readme acceptance: actual released image, real browser, disposable data only."""
import os
import re
import secrets
import subprocess
from pathlib import Path

from playwright.sync_api import expect, sync_playwright

base = "http://127.0.0.1:3000"
artifacts = Path(os.environ["QUICKSTART_ARTIFACTS"])
artifacts.mkdir(parents=True, exist_ok=True)
admin_password = "Test-" + secrets.token_hex(16)
member_password = "Test-" + secrets.token_hex(16)

with sync_playwright() as playwright:
    browser = playwright.chromium.launch()
    page = browser.new_page(viewport={"width": 1280, "height": 1024})
    page.set_default_timeout(25000)

    def go(path):
        page.goto(base + path)

    def login(name, password):
        go("/login")
        page.locator("#username").fill(name)
        page.locator("#password").fill(password)
        page.locator('input[name="login"]').click()

    def save():
        page.get_by_role("button", name="Save", exact=True).click()

    def shot(name):
        page.screenshot(path=str(artifacts / (name + ".png")), full_page=True)

    login("admin", "admin")
    page.locator("#new_password").wait_for()
    page.locator("#password").fill("admin")
    page.locator("#new_password").fill(admin_password)
    page.locator("#new_password_confirmation").fill(admin_password)
    page.locator('input[type="submit"]').click()
    expect(page.get_by_text("Password was successfully updated.", exact=True)).to_be_visible()
    expect(page.get_by_role("link", name="Administration", exact=True)).to_be_visible()

    go("/roles")
    page.get_by_role("link", name="Developer", exact=True).click()
    view_permission = page.locator('input[type="checkbox"][value="view_achievements"]')
    expect(view_permission).not_to_be_checked()
    view_permission.check()
    save()
    expect(page).to_have_url(base + "/roles")
    print("PASS: default Developer role granted view_achievements", flush=True)

    go("/users/new")
    for field, value in {
        "login": "demo_developer", "firstname": "Alex", "lastname": "Demo",
        "mail": "alex@example.invalid", "password": member_password,
        "password_confirmation": member_password,
    }.items():
        page.locator("#user_" + field).fill(value)
    page.locator("#user_must_change_passwd").uncheck()
    page.locator("form#new_user").get_by_role("button", name="Create", exact=True).click()
    page.wait_for_url("**/users/*/edit")
    member_id = page.url.split("/")[-2]
    print("PASS: non-admin test user created", flush=True)

    go("/projects/new")
    page.locator("#project_name").fill("Product launch")
    page.locator("#project_identifier").fill("product-launch")
    for box in page.locator('input[name="project[tracker_ids][]"]').all():
        box.check()
    page.locator('input[type="submit"][name="commit"]').click()
    expect(page).to_have_url(re.compile(r"/projects/product-launch(?:/|\?|$)"))
    print("PASS: project created at", page.url, flush=True)
    go("/projects/product-launch/settings?tab=members")
    page.get_by_role("link", name="New member").click()
    modal = page.locator("#ajax-modal")
    modal.locator(f'#principals input[name="membership[user_ids][]"][value="{member_id}"]').check()
    modal.locator(".roles-selection label").filter(has_text="Developer").locator("input").check()
    modal.locator("#member-add-submit").click()
    expect(page.locator("table.members td.roles").filter(has_text="Developer").first).to_be_visible()
    print("PASS: project membership granted", flush=True)

    # A separate browser context ensures the ordinary user has no admin session.
    page.close()
    page = browser.new_page(viewport={"width": 1280, "height": 1024})
    page.set_default_timeout(25000)
    login("demo_developer", member_password)
    expect(page.locator('a[href="/achievements"]').first).to_be_attached()
    expect(page.get_by_role("link", name="Administration", exact=True)).to_have_count(0)
    go("/projects/product-launch/issues/new")
    page.locator("#issue_subject").fill("Design the first product milestone")
    page.locator('input[type="submit"][name="commit"]').click()
    expect(page).to_have_url(re.compile(r"/issues/\d+(?:\?|$)"))
    expect(page.get_by_text("Design the first product milestone", exact=True).first).to_be_visible()

    go("/achievements")
    for _ in range(15):
        if page.locator(".achievement_entry.unlocked h3", has_text="Hello World").count():
            break
        page.wait_for_timeout(1000)
        page.reload()
    expect(page.locator(".achievement_entry.unlocked h3", has_text="Hello World")).to_have_count(1)
    expect(page.locator(".score_value")).not_to_have_text("0")
    shot("quickstart-achievements")
    go("/achievements/leaderboard")
    expect(page.locator("table").get_by_text("Alex Demo", exact=True)).to_be_visible()
    shot("quickstart-leaderboard")
    print("PASS: fresh default role grant, ordinary project member, committed award, leaderboard")
    # Gallery: exactly the same released image, but clearly labeled synthetic
    # demo history. This follows (and does not affect) the genuine quickstart test.
    def run_ruby(code):
        return subprocess.check_output(
            ["docker", "compose", "exec", "-T", "redmine", "sh", "-c",
             'export SECRET_KEY_BASE="$REDMINE_SECRET_KEY_BASE"; exec bundle exec rails runner "$@"',
             "--", code], cwd=os.environ["QUICKSTART_DIR"], text=True
        )

    seed = r'''
      abort "Not disposable gallery" unless Project.find_by(identifier: "product-launch") &&
        User.find_by(login: "demo_developer")
      require "securerandom"
      actor = User.find_by!(login: "demo_developer")
      project = Project.find_by!(identifier: "product-launch")
      role = Role.find_by!(name: "Developer")
      now = Time.current
      issue_types = %w[CreateFirstIssueAchievement BugHunterAchievement FirstLoveAchievement
        TimeTrackerAchievement ResolveFirstIssueAchievement SpeedRunnerAchievement
        EarlyBirdAchievement PriorityExpertAchievement]
      teams = [["Jamie", "Chen", 8], ["Sam", "Rivera", 6],
               ["Morgan", "Park", 5], ["Taylor", "Reed", 3]]
      award = ->(user, types) {
        types.each do |type|
          next if Achievement.awarded?(user.id, type)
          Achievement.insert_all!([{user_id: user.id, type: type, created_at: now - 2.days,
            updated_at: now - 2.days, notified_at: now - 2.days}])
        end
      }
      award.call(actor, issue_types.first(6))
      teams.each do |first, last, count|
        user = User.new(login: first.downcase + "_demo", firstname: first, lastname: last,
          mail: first.downcase + "@example.invalid", status: User::STATUS_ACTIVE)
        secret = SecureRandom.hex(20)
        user.password = secret
        user.password_confirmation = secret
        user.save!
        Member.create!(project: project, user_id: user.id, role_ids: [role.id])
        award.call(user, issue_types.first(count))
      end
      # Mark only this fresh demo's existing notifications as read before
      # deliberately triggering one actual new award below.
      Achievement.update_all(notified_at: now)
      conditions = {"all" => [{"field" => "notes_present", "op" => "eq", "value" => true},
                              {"field" => "notes_length", "op" => "gte", "value" => 20}]}
      rule = CustomAchievementRule.create!(title: "Sustained Contributor",
        description: "Share four useful updates with your team.", quote: "Every detail matters.",
        category: "social", tier: "silver", points: 20, target_count: 4,
        event_name: "journal.created", condition_json: conditions.to_json, enabled: true)
      2.times { CustomAchievementReceipt.create!(user: actor, custom_achievement_rule: rule,
        event_id: SecureRandom.uuid) }
      draft = CustomAchievementRule.create!(title: "Thoughtful Collaborator",
        description: "Write three substantial project updates.", quote: "Make every update count.",
        category: "social", tier: "silver", points: 20, target_count: 3,
        event_name: "journal.created", condition_json: conditions.to_json, enabled: false)
      puts "GALLERY_DRAFT_ID=#{draft.id}"
    '''
    seeded = run_ruby(seed)
    draft_id = re.search(r"GALLERY_DRAFT_ID=(\d+)", seeded).group(1)

    page.set_viewport_size({"width": 1280, "height": 1400})
    go("/achievements")
    cards = page.locator(".achievement_entry.unlocked")
    assert cards.count() >= 6, "Expected at least six real demo award rows"
    # Crop immediately below all six unlocked issue cards. This retains the
    # true total, all contributing awards and page navigation.
    bottom = max(card.bounding_box()["y"] + card.bounding_box()["height"] for card in cards.all())
    page.screenshot(path=str(artifacts / "achievement-dashboard.png"),
                    clip={"x": 0, "y": 0, "width": 1280, "height": min(1400, int(bottom + 12))})
    progress = page.locator(".achievement_entry").filter(has_text="Sustained Contributor")
    expect(progress).to_contain_text("2/4")
    progress.screenshot(path=str(artifacts / "rule-progress.png"))

    page.set_viewport_size({"width": 1280, "height": 650})
    go("/achievements/leaderboard")
    expect(page.locator(".achievement_leaderboard tbody tr")).to_have_count(5)
    run_ruby('actor = User.find_by!(login: "demo_developer"); Achievement.create!(user: actor, type: "FirstCommentAchievement")')
    toast = page.locator(".achievement_toast", has_text="Voice Heard")
    expect(toast).to_be_visible(timeout=25000)
    page.screenshot(path=str(artifacts / "leaderboard-toast.png"),
                    clip={"x": 0, "y": 0, "width": 1280, "height": 520})

    # Actual editable draft, not the sealed rule shown before.
    page.close()
    page = browser.new_page(viewport={"width": 1280, "height": 1100})
    login("admin", admin_password)
    go("/admin/custom_achievements/" + draft_id + "/edit")
    expect(page.locator("#custom-rule-editor select").first).to_be_enabled()
    expect(page.locator("#custom_achievement_rule_title")).to_have_value("Thoughtful Collaborator")
    page.screenshot(path=str(artifacts / "rule-editor.png"), full_page=True)
    print("PASS: released-image synthetic demo gallery with editable rule and live toast", flush=True)
    browser.close()
