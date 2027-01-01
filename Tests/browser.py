"""Playwright browser test using an independent in-memory receiver."""
import os, hmac, hashlib
from pathlib import Path
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from playwright.sync_api import sync_playwright

secret=b'ABCDEFGHJKLMNPQRSTUV'
received=[]
def accept(ws):
    challenge=os.urandom(16)
    cipher=AESGCM(hashlib.sha256(secret+challenge).digest())
    def route(frame):
        payload=cipher.decrypt(len(received).to_bytes(12,'big'),frame,None).decode()
        received.append(payload)
        if payload=='hello': ws.send(bytes([1]))
    ws.on_message(route)
    ws.send(challenge+hmac.digest(secret,challenge,'sha256'))

with sync_playwright() as pw:
    browser=pw.chromium.launch(executable_path='/usr/bin/google-chrome')
    page=browser.new_page(viewport={'width':1180,'height':760})
    page.set_default_timeout(7000)
    page.on('pageerror',lambda exc: print('JS error', exc))
    page.on('console',lambda msg: print(msg.text[:200]))
    page.route_web_socket('ws://192.168.1.9:49716/**',accept)
    page.goto(Path('AirLink.html').resolve().as_uri())
    page.screenshot(path='pc.png')
    def submit(addr,key):
        page.fill('#host',addr)
        page.fill('#code',key)
        page.click('#connect')
    submit('192.168.1.9','2222-2222-2222-2222-2222')
    page.wait_for_selector('#msg:visible')
    print(page.inner_text('#msg'))
    assert not received
    submit('192.168.1.9','abcd-efgh-jklm-npqr-stuv')
    page.wait_for_selector('#capture:enabled')
    page.keyboard.press('KeyR')
    page.wait_for_timeout(100)
    assert [m for m in received if m != 'ping']==['hello'],received
    page.click('#capture')
    page.wait_for_timeout(100)
    print(page.inner_text('#state'))
    page.keyboard.down('Shift')
    page.keyboard.press('KeyW')
    page.mouse.move(101,202)
    page.mouse.move(106,218)
    page.mouse.down(button='right')
    page.mouse.up(button='right')
    page.mouse.wheel(0,100)
    page.keyboard.press('F8')
    page.keyboard.press('Escape')
    page.keyboard.up('Shift')
    page.keyboard.press('KeyA')
    page.wait_for_timeout(500)
    print(received)
    for msg in ['k ShiftLeft 1','k KeyW 1','k KeyW 0','b 3 1','b 3 0','w -120 0','k Escape 1','k Escape 0','reset','ping']:
        assert msg in received,msg
    assert not any('KeyA' in x for x in received)
    assert any(x.startswith("m ") for x in received)
    page.click('#connect')
    assert page.inner_text('#state').lower()=='offline'
    browser.close()
