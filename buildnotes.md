template: project
project: standout
readme: src/_README.md
changelog: CHANGELOG.md
download_title: StandOut
download_id: 133
download_url: https://github.com/ttscoff/standout/releases/latest/download/StandOut.dmg
sparkle_version: 2.11.0
sparkle_feed: https://updates.brettterpstra.com/standout.xml
sparkle_appcast: standout.xml
s3_bucket: standout-updates
s3_region: us-east-1
cloudfront_id: E3V5SM5CO4DT95
sparkle_key_account: standout
download_prefix: https://updates.brettterpstra.com/
notes_prefix: https://updates.brettterpstra.com/release-notes/

# StandOut Build Notes

StandOut is a document-based Mac app. The app target lives in `StandOut/`, the document model in `Sources/StandOutCore/`, and the Xcode project is generated from `project.yml`. Sparkle 2.11.0 checks `https://updates.brettterpstra.com/standout.xml`.

Day-to-day builds are unsigned. A release that Sparkle can install is Developer ID signed, hardened, notarized, and stapled. The private update key stays in the login keychain under the account `standout`. Only the public key is written to `Config/SparklePublicEDKey.xcconfig`.

Regenerate the Xcode project with the Regenerate topic. Running `xcodegen generate` by itself labels `StandOut.icon` as `wrapper.icon`, and the asset compiler then ignores the icon.

## Build

Debug build used while working. Signing stays off.

```run
#!/usr/bin/env bash
set -euo pipefail
xcodebuild \
  -project StandOut.xcodeproj \
  -scheme StandOut \
  -configuration Debug \
  -destination 'platform=macOS' \
  build \
  CODE_SIGNING_ALLOWED=NO
```

## Test

Package tests. Compiler errors and failing cases still print. The suite summary is one line per suite.

```run
#!/usr/bin/env bash
set -o pipefail
swift test 2>&1 | python3 -c '
import sys, re
suite_re = re.compile(r"Test Suite '\''([^'\'']+)'\'' (passed|failed)")
exec_re = re.compile(r"Executed (\d+) tests?, with (\d+) failures")
suite = None
total = failed = None
for line in sys.stdin:
    m = suite_re.search(line)
    if m:
        suite = m.group(1)
        continue
    if suite and exec_re.search(line):
        n, f = exec_re.search(line).groups()
        if suite not in ("All tests", "Selected tests") and not suite.endswith(".xctest"):
            extra = f", {f} failed" if f != "0" else ""
            print(f"  {suite:<40} {n:>4} passed{extra}")
        if suite in ("All tests", "Selected tests") and total is None:
            total, failed = n, f
        suite = None
        continue
    if "error:" in line or re.search(r"failed \(", line):
        print(line.rstrip())
if total:
    print(f"\n{total} tests, {failed} failed")
'
```

## Regenerate Xcode project

Rewrite `StandOut.xcodeproj` from `project.yml` and restore `StandOut.icon` to `folder.iconcomposer.icon`.

@run(./scripts/regenerate-project.sh)

## Bump version (increment:patch)

Updates `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, then regenerates the Xcode project.

`howzit -r bump` uses patch. Also `minor`, `major`, `build` (build number only), or `none` (leave the version alone when Deploy is run again after a failure).

```run
#!/usr/bin/env bash
set -euo pipefail
python3 scripts/bump-version.py "${increment:patch}"
./scripts/regenerate-project.sh
```

## Set up Sparkle keys

Creates the EdDSA key in the login keychain if this Mac does not already have one for the account `standout`, then writes the public key into `Config/SparklePublicEDKey.xcconfig`.

Allow the keychain prompt. The private key is not written into the repo. Export a backup later with `generate_keys --account standout -x` and keep that file outside the project. Do this once before the first Deploy, then build again so the key is inside the app.

```run
#!/usr/bin/env bash
set -euo pipefail
export SPARKLE_KEY_ACCOUNT="[%sparkle_key_account]"
./scripts/setup-sparkle-keys.sh
```

## Deploy (increment:patch)

Bumps the version, updates `CHANGELOG.md` with `changelog -u`, builds a Developer ID release, notarizes it, zips it without AppleDouble files, writes `standout.xml`, and uploads the zip, release notes, and feed to S3. Then it builds a notarized `StandOut.dmg`, commits the version files and changelog as `Release X.Y.Z (BUILD)`, and creates annotated tag `X.Y.Z` if it does not already exist. After the tag, it pushes the tag, attaches `StandOut.dmg` to the GitHub release, updates the StandOut project page and changelog on the blog, and points the download row at the latest GitHub disk image. A failure stops the rest, so a failed publish does not commit or tag.

`howzit -r deploy` bumps the patch number. `howzit -r deploy -- none` ships the version already in `project.yml` (use that for the first public build if 1.0 should be the version on the feed, and when a publish fails after the bump).

`changelog -u` is passed `-v` with `MARKETING_VERSION` from `project.yml`. Commit `@new`, `@fixed`, `@changed`, `@improved`, and `@breaking` lines before Deploy so the changelog has notes to collect.

Before the first run: create the bucket and CloudFront distribution (Set up the updates CDN) and run Set up Sparkle keys. Notarization uses the same App Store Connect API key as Marked. Replace `NONE` in `cloudfront_id` at the top of this file with the distribution id so each publish clears the cached feed.

DropDMG cannot be called from inside Cursor, so Deploy stops before the version bump when it is running in Cursor. Run Deploy from Terminal.

### Check for Cursor

Stops Deploy before the version bump if this command is running inside Cursor. Run Deploy from Terminal instead.

```run
#!/usr/bin/env bash
set -euo pipefail

in_cursor=false

if [[ "${CURSOR_AGENT:-}" == "1" || -n "${CURSOR_CLI:-}" ]]; then
  in_cursor=true
fi
if [[ "${__CFBundleIdentifier:-}" == "com.todesktop.230313mzl4w4u92" ]]; then
  in_cursor=true
fi
if [[ "${VSCODE_IPC_HOOK:-}" == *"/Cursor/"* || "${VSCODE_GIT_ASKPASS_NODE:-}" == *"/Cursor.app/"* ]]; then
  in_cursor=true
fi

pid=$$
while [[ "$pid" =~ ^[0-9]+$ ]] && (( pid > 1 )); do
  command_name=$(ps -p "$pid" -o comm= 2>/dev/null || true)
  if [[ "$command_name" == *"/Cursor.app/"* || "$command_name" == *"Cursor Helper"* ]]; then
    in_cursor=true
    break
  fi
  parent=$(ps -p "$pid" -o ppid= 2>/dev/null | tr -d '[:space:]')
  if [[ -z "$parent" || "$parent" == "$pid" ]]; then
    break
  fi
  pid="$parent"
done

if [[ "$in_cursor" == true ]]; then
  echo "error: Deploy cannot run inside Cursor because DropDMG cannot be called from Cursor." >&2
  echo "Run howzit -r deploy from Terminal. The version was not changed." >&2
  exit 1
fi

echo "→ not running in Cursor"
```

@include(Bump version[${increment}])

### Update changelog

Write this release into `CHANGELOG.md` from commits since the last tag.

```run
#!/usr/bin/env bash
set -euo pipefail
if ! command -v changelog >/dev/null 2>&1; then
  echo "error: changelog is not on PATH" >&2
  exit 1
fi
VERSION=$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' project.yml | head -n 1)
if [[ -z "$VERSION" ]]; then
  echo "error: could not read MARKETING_VERSION from project.yml" >&2
  exit 1
fi
if [[ ! -f CHANGELOG.md ]]; then
  printf '# Changelog\n\n' > CHANGELOG.md
fi
echo "→ changelog -u -v $VERSION"
changelog -u CHANGELOG.md -v "$VERSION" StandOut
```

### Build release

Developer ID signed Release app at `build/StandOut.app`, with the hardened runtime and a timestamp. After Xcode finishes, Sparkle's nested helpers are signed again: Xcode recopies `Sparkle.framework` from the package with Sparkle's ad-hoc signatures, and notarization rejects those. Needs a Developer ID Application certificate.

@run(./scripts/build-release.sh)

### Publish Sparkle update

Notarizes and staples `build/StandOut.app`, zips it with `ditto -c -k --sequesterRsrc --keepParent` (so `._` files stay out of the bundle and `Sparkle.framework/Versions/Current` stays a symlink), generates `standout.xml`, and uploads to `s3://[%s3_bucket]/`. Publish stops if notarization is not Accepted, and prints Apple's log.

Release notes start as Markdown. If `build/updates/release-notes/StandOut-VERSION.md` is missing, `changelog -u` writes it. The editor opens that Markdown file. After it closes, Apex renders standalone HTML with `scripts/sparkle_release_notes.css` embedded. An existing Markdown file is reused so a retry keeps the edits.

Versioned zips are cached for a year. `standout.xml` is cached for 60 seconds. Release notes are cached for 5 minutes. Set `SKIP_EDITOR_WAIT=1` to skip the editor and still render the Markdown with Apex.

@run?(SPARKLE_S3_BUCKET="[%s3_bucket]" SPARKLE_S3_REGION="[%s3_region]" CLOUDFRONT_DISTRIBUTION_ID="[%cloudfront_id]" SPARKLE_FEED_URL="[%sparkle_feed]" SPARKLE_APPCAST="[%sparkle_appcast]" SPARKLE_KEY_ACCOUNT="[%sparkle_key_account]" SPARKLE_DOWNLOAD_PREFIX="[%download_prefix]" SPARKLE_NOTES_PREFIX="[%notes_prefix]" ./scripts/publish-update.sh)

### Build disk image

Builds `build/StandOut.dmg` from the stapled app with the DropDMG configuration named StandOut. The file name stays `StandOut.dmg`. DropDMG signs the image with Developer ID. The script then notarizes and staples the DMG. DropDMG talks to its own app, so run Deploy from Terminal. Deploy stops before the version bump when it is running in Cursor.

@run(./scripts/make-dmg.sh)

### Tag release

Commits `project.yml`, the Xcode project, and `CHANGELOG.md` when this topic changed them, then creates an annotated git tag named with the marketing version. The tag message is that version's section from `CHANGELOG.md`. Leaves an existing tag alone. GitHub release pushes the tag.

```run
#!/usr/bin/env bash
set -euo pipefail

MARKETING=$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' project.yml | head -n 1)
BUILD=$(sed -n 's/^[[:space:]]*CURRENT_PROJECT_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' project.yml | head -n 1)
if [[ -z "$MARKETING" || -z "$BUILD" ]]; then
  echo "error: could not read MARKETING_VERSION / CURRENT_PROJECT_VERSION from project.yml" >&2
  exit 1
fi

files=()
for path in project.yml StandOut.xcodeproj/project.pbxproj CHANGELOG.md; do
  if [[ -e "$path" ]]; then
    files+=("$path")
  fi
done

echo "→ commit release files"
git add -- "${files[@]}"
if ! git diff --cached --quiet -- "${files[@]}"; then
  git commit -m "Release $MARKETING ($BUILD)" -- "${files[@]}"
else
  echo "  no release file changes to commit"
fi

if git rev-parse -q --verify "refs/tags/$MARKETING" >/dev/null; then
  echo "→ tag $MARKETING already exists"
else
  echo "→ tag $MARKETING"
  notes="$(mktemp -t standout-tag)"
  ./scripts/changelog-section.sh "$MARKETING" > "$notes"
  git tag -a "$MARKETING" --cleanup=verbatim -F "$notes"
  rm -f "$notes"
  echo "  tagged $MARKETING"
fi
```

### GitHub release

Pushes the current branch and the version tag, then creates the GitHub release if it does not exist. Release notes are that version's section from `CHANGELOG.md`. Attaches `build/StandOut.dmg` as `StandOut.dmg`. A later release with the same file name is what `releases/latest/download/StandOut.dmg` serves.

@run(./scripts/github-release.sh)

@include(Update GitHub README)
@include(Update Blog Project)
@include(Update Download)

@after
- Deploy the blog with the new project page, changelog, and download
@end

## Update GitHub README

Writes `README.md` from `src/_README.md` for GitHub. Jekyll blocks stay out. The version comes from `project.yml`, so this does not need a git tag.

```run
#!/usr/bin/env ruby
# frozen_string_literal: true

src = 'src/_README.md'
dest = 'README.md'
readme = File.read(src)
content = readme.match(/(?<=<!--README-->)(.*?)(?=<!--END README-->)/m)[0]
version = File.read('project.yml')[/MARKETING_VERSION:\s*"([^"]+)"/, 1]
raise 'could not read MARKETING_VERSION from project.yml' if version.nil? || version.empty?

content.gsub!(/<!--VER-->(.*?)<!--END VER-->/, version)
content.gsub!(/<!--GITHUB-->(.*?)<!--END GITHUB-->/m, '\1')
content.gsub!(/<!--JEKYLL-->(.*?)<!--END JEKYLL-->/m, '\1')
content.gsub!(/<!--JEKYLL(.*?)-->/m, '')
content.gsub!(/\n{3,}/, "\n\n")
File.write(dest, content.strip + "\n")
puts "Wrote #{dest}"
```

## Update Download

Updates the StandOut row in `~/Sites/dev/bt/downloads.csv`. The file URL is `[%download_url]`. The row is rewritten in place. This does not commit or push the blog.

```run
#!/usr/bin/env ruby
# frozen_string_literal: true

require 'csv'

project = File.read('project.yml')
version = project[/MARKETING_VERSION:\s*"([^"]+)"/, 1]
raise 'could not read MARKETING_VERSION from project.yml' if version.to_s.empty?

path = File.expand_path('~/Sites/dev/bt/downloads.csv')
lines = File.readlines(path)
index = lines.index { |line| line.start_with?('133,') || line.split(',', 3)[1] == 'StandOut' }
raise 'StandOut download row not found' unless index

row = CSV.parse_line(lines[index])
row[2] = '[%download_url]'
row[3] = version
row[6] = '/images/projecticons/standout.png'
row[7] = Time.now.strftime('%a %b %d %H:%M:%S %z %Y')
lines[index] = CSV.generate_line(row)
File.write(path, lines.join)
puts "Updated StandOut download to #{version}"
```

## Set up the updates CDN

The bucket stays private. CloudFront is the only thing that reads it, using Origin Access Control. The feed is `https://updates.brettterpstra.com/standout.xml`. These steps are not a runnable topic.

Create the bucket in us-east-1 and name it `standout-updates` (or change `s3_bucket` above if the name is taken). Block all public access. Object Ownership is "Bucket owner enforced" so ACLs stay off. Leave static website hosting off. Versioning is optional.

Request a public certificate in AWS Certificate Manager in us-east-1 for `updates.brettterpstra.com`. CloudFront only uses certificates from us-east-1. DNS validation is the usual path.

Create a CloudFront distribution:

- Origin domain is the bucket's REST endpoint (`standout-updates.s3.us-east-1.amazonaws.com`), not the website endpoint.
- Origin access is Origin Access Control, signing requests with SigV4. Apply the bucket policy CloudFront offers. That policy allows `s3:GetObject` only for this distribution. Do not add a public bucket policy.
- Viewer protocol policy redirects HTTP to HTTPS.
- Allowed methods are GET and HEAD.
- Alternate domain name is `updates.brettterpstra.com`, with the us-east-1 certificate.
- Compress objects automatically.
- Cache policy is CachingOptimized. It keeps the Cache-Control set at upload time: long for a versioned zip, short for `standout.xml`.
- Leave the default root object empty.

At the DNS host for brettterpstra.com, add a CNAME from `updates` to the distribution domain (`dxxxx.cloudfront.net`). On Route 53, use an alias A record to the distribution instead of a CNAME.

Copy the distribution id (it looks like `E1234567890`) over `NONE` in `cloudfront_id` at the top of this file.

After the first upload, `curl -I https://updates.brettterpstra.com/standout.xml` should return 200 and `Content-Type: application/xml`. Sparkle does not need CORS.

The same setup from the AWS CLI, after `aws configure`. Replace the certificate ARN and the Hosted Zone id. This block is an example, not a Howzit topic.

```bash
aws s3api create-bucket --bucket standout-updates --region us-east-1
aws s3api put-public-access-block --bucket standout-updates \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true

aws acm request-certificate --region us-east-1 \
  --domain-name updates.brettterpstra.com \
  --validation-method DNS

aws cloudfront create-origin-access-control \
  --origin-access-control-config \
  Name=standout-updates,OriginAccessControlOriginType=s3,SigningBehavior=always,SigningProtocol=sigv4

# Create the distribution in the console once the certificate is Issued.
# The console writes the bucket policy for the OAC. Then:
aws cloudfront get-distribution --id DISTRIBUTION_ID --query 'Distribution.DomainName' --output text
```

Notarization uses the same App Store Connect API key as Marked. Key `37H83Y9RS8` is built into `scripts/publish-update.sh`. The `.p8` lives at `~/.appstoreconnect/private_keys/AuthKey_37H83Y9RS8.p8` and is not in the repo. Override with the same environment variables Marked uses: `MARKED_ASC_KEY_PATH`, `MARKED_ASC_KEY_ID`, and `MARKED_ASC_ISSUER_ID`. Set `NOTARY_PROFILE` to use a notarytool keychain profile instead.

## Verify Sparkle feed

Fetch the live feed after DNS is in place.

```run
#!/usr/bin/env bash
set -euo pipefail
curl -fsSIL "https://updates.brettterpstra.com/standout.xml" | head -n 20
echo "----"
curl -fsSL "https://updates.brettterpstra.com/standout.xml" | head -n 40
```
