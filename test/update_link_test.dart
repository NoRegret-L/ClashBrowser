import 'dart:convert';

import 'package:clashbrowser/core/update_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds the accepted tvv.tw version-pinned HAP URL', () {
    expect(
      harmonyTvvUrlForTag('v0.0.4'),
      'https://tvv.tw/github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap',
    );
    expect(
      harmonyLatestReleaseApi,
      'https://tvv.tw/api.github.com/repos/NoRegret-L/ClashBrowser/releases/latest',
    );
  });

  test('rejects unsafe or unsupported release tags', () {
    for (final tag in [
      '',
      '0.0.4',
      'v0.0.4/../../other',
      'v0.0.4?download=1',
      'v0.0.4-rc1',
      'v1',
    ]) {
      expect(harmonyTvvUrlForTag(tag), isNull, reason: tag);
    }
  });

  test('parses only a latest official release with an uploaded unsigned HAP', () {
    final digest = 'sha256:${List.filled(64, "a").join()}';
    final target = parseHarmonyReleaseMetadata(jsonEncode({
      'tag_name': 'v0.0.4',
      'draft': false,
      'prerelease': false,
      'assets': [
        {
          'name': 'clashbrowser-unsigned.hap',
          'state': 'uploaded',
          'browser_download_url':
              'https://github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap',
          'digest': digest,
        },
      ],
    }));

    expect(target.releaseTag, 'v0.0.4');
    expect(
      target.acceleratedUrl,
      'https://tvv.tw/github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap',
    );
    expect(
      target.officialUrl,
      'https://github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap',
    );
    expect(target.sha256, digest);
  });

  test('rejects draft, prerelease, missing HAP and mismatched asset URLs', () {
    final valid = {
      'tag_name': 'v0.0.4',
      'draft': false,
      'prerelease': false,
      'assets': [
        {
          'name': 'clashbrowser-unsigned.hap',
          'state': 'uploaded',
          'browser_download_url':
              'https://github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap',
        },
      ],
    };

    for (final invalid in [
      {...valid, 'draft': true},
      {...valid, 'prerelease': true},
      {...valid, 'assets': <Object>[]},
      {
        ...valid,
        'assets': [
          {
            'name': 'clashbrowser-unsigned.hap',
            'state': 'uploaded',
            'browser_download_url': 'https://example.com/fake.hap',
          },
        ],
      },
    ]) {
      expect(
        () => parseHarmonyReleaseMetadata(jsonEncode(invalid)),
        throwsFormatException,
      );
    }
  });

  test('external-link allowlist accepts only official and versioned tvv HAPs', () {
    expect(isAllowedHarmonyUpdateLink(harmonyReleasePage), isTrue);
    expect(isAllowedHarmonyUpdateLink(harmonyPublicHap), isTrue);
    expect(
      isAllowedHarmonyUpdateLink(
        'https://tvv.tw/github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap',
      ),
      isTrue,
    );
    expect(
      isAllowedHarmonyUpdateLink(
        'https://tvv.tw/github.com/other/repo/releases/download/v0.0.4/clashbrowser-unsigned.hap',
      ),
      isFalse,
    );
    expect(
      isAllowedHarmonyUpdateLink(
        'https://tvv.tw/github.com/NoRegret-L/ClashBrowser/releases/download/v0.0.4/clashbrowser-unsigned.hap?token=x',
      ),
      isFalse,
    );
  });
}
