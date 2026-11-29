import unittest

from check_backend_abi import check_version_output


class BackendAbiCheckTest(unittest.TestCase):
    def test_accepts_ubuntu_2204_glibc_and_gcc_baseline(self):
        output = """Version needs section '.gnu.version_r' contains 3 entries:
  File: libc.so.6 Cnt: 1
    Name: GLIBC_2.35 Flags: none Version: 1
  File: libstdc++.so.6 Cnt: 1
    Name: GLIBCXX_3.4.30 Flags: none Version: 2
"""
        versions = check_version_output(output)
        self.assertEqual(versions["GLIBC"][0], "GLIBC_2.35")
        self.assertEqual(versions["GLIBCXX"][0], "GLIBCXX_3.4.30")

    def test_rejects_newer_glibc_symbol(self):
        output = "Version needs section .gnu.version_r\nName: GLIBC_2.38 Flags: none Version: 1\n"
        with self.assertRaisesRegex(ValueError, "GLIBC_2.38"):
            check_version_output(output)

    def test_rejects_newer_libstdcxx_symbol(self):
        output = "Version needs section .gnu.version_r\nName: GLIBCXX_3.4.31 Flags: none Version: 1\n"
        with self.assertRaisesRegex(ValueError, "GLIBCXX_3.4.31"):
            check_version_output(output)

    def test_requires_dynamic_version_needs_section(self):
        with self.assertRaisesRegex(ValueError, "no dynamic version-needs"):
            check_version_output("no ELF version information")


if __name__ == "__main__":
    unittest.main()
