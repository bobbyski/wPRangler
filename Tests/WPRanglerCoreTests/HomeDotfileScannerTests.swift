// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("HomeDotfileScanner Pure-Swift Parsers")
struct HomeDotfileScannerTests {
    @Test("Parses classic and nested users blocks in ~/.config/gh/hosts.yml")
    func parsesGHHostsYAML() {
        let yaml = """
        # GitHub CLI hosts
        github.corp.internal:
          user: bobby
          oauth_token: "ghp_enterprise_secret_123"
          git_protocol: https
        github.com:
          users:
            bobby-dev:
              oauth_token: ghp_personal_nested_456 # inline comment
          git_protocol: ssh
        """

        let creds = HomeDotfileScanner.parseGHHostsYAML(yaml, sourcePath: "/tmp/hosts.yml")
        #expect(creds.count == 2)
        #expect(creds[0].host == "github.corp.internal")
        #expect(creds[0].login == "bobby")
        #expect(creds[0].token == "ghp_enterprise_secret_123")
        #expect(creds[0].source == .ghHostsYAML)

        #expect(creds[1].host == "github.com")
        #expect(creds[1].login == "bobby-dev")
        #expect(creds[1].token == "ghp_personal_nested_456")
    }

    @Test("Parses RFC 3986 URLs in ~/.git-credentials")
    func parsesGitCredentials() {
        let content = """
        # comment line
        https://bobby:ghp_gitcred_789@github.com
        https://svc-user:ghp_ghe_999@github.corp.internal
        not-a-valid-line
        """

        let creds = HomeDotfileScanner.parseGitCredentials(content, sourcePath: "/tmp/.git-credentials")
        #expect(creds.count == 2)
        #expect(creds[0].host == "github.com")
        #expect(creds[0].login == "bobby")
        #expect(creds[0].token == "ghp_gitcred_789")
        #expect(creds[0].source == .gitCredentials)

        #expect(creds[1].host == "github.corp.internal")
        #expect(creds[1].login == "svc-user")
        #expect(creds[1].token == "ghp_ghe_999")
    }

    @Test("Parses single-line and multi-line machine entries in ~/.netrc")
    func parsesNetrc() {
        let content = """
        # netrc entries
        machine api.github.com login bobby password ghp_netrc_111
        machine github.corp.internal
          login corp-bobby
          password ghp_netrc_222
        """

        let creds = HomeDotfileScanner.parseNetrc(content, sourcePath: "/tmp/.netrc")
        #expect(creds.count == 2)
        #expect(creds[0].host == "github.com")
        #expect(creds[0].login == "bobby")
        #expect(creds[0].token == "ghp_netrc_111")
        #expect(creds[0].source == .netrc)

        #expect(creds[1].host == "github.corp.internal")
        #expect(creds[1].login == "corp-bobby")
        #expect(creds[1].token == "ghp_netrc_222")
    }

    @Test("Enforces precedence: hosts.yml > .git-credentials > .netrc")
    func enforcesPrecedenceInHomeDirectory() throws {
        let tempHome = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-home-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempHome) }

        let ghDir = tempHome.appendingPathComponent(".config/gh", isDirectory: true)
        try FileManager.default.createDirectory(at: ghDir, withIntermediateDirectories: true)

        try """
        github.com:
          user: bobby
          oauth_token: ghp_from_hosts_yml
        """.write(to: ghDir.appendingPathComponent("hosts.yml"), atomically: true, encoding: .utf8)

        try """
        https://bobby:ghp_from_git_credentials@github.com
        https://other:ghp_other_from_git_cred@github.corp.internal
        """.write(to: tempHome.appendingPathComponent(".git-credentials"), atomically: true, encoding: .utf8)

        try """
        machine github.corp.internal login other password ghp_from_netrc
        machine github.third.internal login third password ghp_third_netrc
        """.write(to: tempHome.appendingPathComponent(".netrc"), atomically: true, encoding: .utf8)

        let scanner = HomeDotfileScanner()
        let results = scanner.scan(in: tempHome)

        #expect(results.count == 3)
        let ghBobby = results.first { $0.host == "github.com" && $0.login == "bobby" }
        #expect(ghBobby?.token == "ghp_from_hosts_yml")
        #expect(ghBobby?.source == .ghHostsYAML)

        let corpOther = results.first { $0.host == "github.corp.internal" && $0.login == "other" }
        #expect(corpOther?.token == "ghp_other_from_git_cred")
        #expect(corpOther?.source == .gitCredentials)

        let third = results.first { $0.host == "github.third.internal" }
        #expect(third?.token == "ghp_third_netrc")
        #expect(third?.source == .netrc)
    }
}
