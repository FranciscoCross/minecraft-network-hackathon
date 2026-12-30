import sys, asyncio
from playwright.async_api import async_playwright
async def main(src, dst, w, h):
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={'width':w,'height':h}, device_scale_factor=1.5)
        await pg.goto('file://'+src); await pg.wait_for_timeout(400)
        await pg.screenshot(path=dst, full_page=False)
        await b.close()
asyncio.run(main(sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])))
