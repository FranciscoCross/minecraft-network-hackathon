import sys, asyncio
from playwright.async_api import async_playwright
async def main(vs):
    async with async_playwright() as p:
        b = await p.chromium.launch()
        pg = await b.new_page(viewport={'width':1600,'height':900}, device_scale_factor=1.5)
        pg.on('console', lambda m: print('console:', m.text))
        pg.on('pageerror', lambda e: print('ERR:', e))
        for v in vs:
            await pg.goto(f'file://{sys.argv[1]}/banner.html#{v}')
            await pg.reload()
            await pg.evaluate('document.fonts.ready')
            await pg.wait_for_timeout(300)
            await pg.locator('#c').screenshot(path=f'out/{v}.png')
        await b.close()
asyncio.run(main(sys.argv[2:]))
