const assert = require("node:assert/strict");
const { chromium } = require("../../../frontend/node_modules/playwright");

async function main() {
    const origin = "http://127.0.0.1:1534";
    const browser = await chromium.launch({ channel: "msedge" });
    try {
        const context = await browser.newContext({ serviceWorkers: "block" });
        await context.route("**/*", route =>
            new URL(route.request().url()).origin === origin ? route.continue() : route.abort("internetdisconnected"));
        const page = await context.newPage();
        await page.goto(origin + "/login");
        await page.locator("#email").fill(process.env.BOOTSTRAP_ADMIN_EMAIL);
        await page.locator("#password").fill(process.env.BOOTSTRAP_ADMIN_PASSWORD);
        const response = page.waitForResponse(result =>
            result.url() === origin + "/api/v1/auth/login" && result.request().method() === "POST");
        await page.getByRole("button", { name: "Sign in", exact: true }).click();
        const login = await response;
        assert.equal(login.status(), 200);
        assert.ok((await login.json()).access_token, "expected an access token");
        await page.waitForURL(url => url.pathname !== "/login");
        console.log("Offline browser sign-in passed.");
    } finally {
        await browser.close();
    }
}

main().catch(error => {
    console.error(error);
    process.exitCode = 1;
});
