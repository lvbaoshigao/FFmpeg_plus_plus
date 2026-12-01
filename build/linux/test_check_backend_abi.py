import unittest

from check_backend_abi import check_stack_output, check_version_output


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

    def test_accepts_ubuntu_2404_arm64_baseline_without_weakening_x64(self):
        output = ("Version needs section .gnu.version_r\n"
                  "Name: GLIBC_2.39 Flags: none Version: 1\n"
                  "Name: GLIBCXX_3.4.33 Flags: none Version: 2\n")
        versions = check_version_output(output, baseline="24.04")
        self.assertEqual(versions["GLIBC"][0], "GLIBC_2.39")
        self.assertEqual(versions["GLIBCXX"][0], "GLIBCXX_3.4.33")
        with self.assertRaisesRegex(ValueError, "Ubuntu 22.04"):
            check_version_output(output)

    def test_rejects_versions_newer_than_ubuntu_2404(self):
        for version in ("GLIBC_2.40", "GLIBCXX_3.4.34"):
            with self.subTest(version=version):
                with self.assertRaisesRegex(ValueError, version):
                    check_version_output(
                        f"Version needs section .gnu.version_r\nName: {version} Flags: none\n",
                        baseline="24.04",
                    )

    def test_requires_dynamic_version_needs_section(self):
        with self.assertRaisesRegex(ValueError, "no dynamic version-needs"):
            check_version_output("no ELF version information")

    def test_rejects_executable_process_stack(self):
        with self.assertRaisesRegex(ValueError, "executable GNU_STACK"):
            check_stack_output("GNU_STACK 0x0 0x0 0x0 0x0 0x0 RWE 0x10")

    def test_accepts_non_executable_process_stack(self):
        check_stack_output("GNU_STACK 0x0 0x0 0x0 0x0 0x0 RW 0x10")


if __name__ == "__main__":
    unittest.main()