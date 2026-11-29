import json, threading, unittest, urllib.request, urllib.error
from http.server import ThreadingHTTPServer
from server import LabState, handler, local_address

class TestLab(unittest.TestCase):
    def setUp(self):
        self.state = LabState()
        self.server = ThreadingHTTPServer(('127.0.0.1', 0), handler(self.state))
        self.thread = threading.Thread(target=self.server.serve_forever,daemon=True); self.thread.start()
        self.url = f'http://127.0.0.1:{self.server.server_port}'
    def tearDown(self):
        self.server.shutdown();self.server.server_close();self.thread.join()
    def request(self,path,body=None,code=None):
        r=urllib.request.Request(self.url+path,data=None if body is None else json.dumps(body).encode(),headers={'X-Lab-Code':self.state.code if code is None else code})
        try:
            with urllib.request.urlopen(r,timeout=2) as x:return x.status,json.load(x)
        except urllib.error.HTTPError as x:return x.code,json.load(x)
    def test_roundtrip(self):
        offer={'type':'offer','sdp':'v=0\r\n'}; answer={'type':'answer','sdp':'v=0\r\n'}
        self.assertEqual(self.request('/offer')[0],404)
        self.assertEqual(self.request('/offer',offer,code='wrong')[0],403)
        self.assertEqual(self.request('/answer',answer)[0],400)
        self.assertEqual(self.request('/offer',offer)[0],200)
        self.assertEqual(self.request('/offer'),(200,offer))
        self.assertEqual(self.request('/answer',answer)[0],200)
        self.assertEqual(self.request('/answer'),(200,answer))
        self.assertEqual(self.request('/answer',answer)[0],409)
        self.assertEqual(self.request('/reset',{})[0],200)
        self.assertEqual(self.request('/answer')[0],404)
    def test_reject(self):
        self.assertEqual(self.request('/offer',{'type':'answer','sdp':'v=0'})[0],400)
        self.assertFalse(local_address('8.8.8.8'));self.assertFalse(local_address('172.32.0.1'));self.assertTrue(local_address('172.16.0.1'))
    def test_page(self):
        with urllib.request.urlopen(self.url) as r:self.assertIn(self.state.code,r.read().decode())
if __name__=='__main__':unittest.main()
