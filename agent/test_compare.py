import unittest

import compare


class CompareTests(unittest.TestCase):
    def test_linux_cpu(self):
        # iowait counts as idle. guest time already appears in user time.
        a = b"cpu 1 1 1 1 1 1 1 1 1 1"
        b = b"cpu 3 1 1 6 2 1 3 1 3 1"
        self.assertAlmostEqual(compare.linux_cpu(a, b), 40)

    def test_mac_memory(self):
        vm = b"""Mach Virtual Memory Statistics: (page size of 16384 bytes)
Anonymous pages: 500.
Pages purgeable: 20.
Pages wired down: 100.
Pages occupied by compressor: 30.
"""
        self.assertEqual(compare.mac_used(vm), 610 * 16384)

    def test_projection(self):
        raw = b" 23  2 /bin/app one\n  7 11 /bin/two\n 5 4 /bin/three"
        rows = compare.ps_rows(raw)
        self.assertEqual(rows[0], {"pid": 7, "name": "two", "bytes": 11264})
        self.assertEqual(rows[-1]["name"], "app one")
        self.assertEqual(compare.project("top", {"processes": [
            {"pid": 7, "process": "two", "footprint_bytes": 11264, "app": "two"}
        ]}), rows[:1])

    def test_df(self):
        self.assertEqual(compare.df(b"Filesystem 1024-blocks Used Available Capacity Mounted on\n"
                                    b"/dev/a 2000 1000 900 51% /\n"),
                         {"disk_total_bytes": 2048000, "disk_free_bytes": 921600})


if __name__ == "__main__":
    unittest.main()
