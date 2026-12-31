"""Readme acceptance: actual released image, real browser, disposable data only."""
import os
import re
import secrets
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
    browser.close()
