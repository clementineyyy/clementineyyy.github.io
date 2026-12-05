#!/usr/bin/env bash
set -euo pipefail

tmp_dir="$(mktemp -d)"
tmp_override="${tmp_dir}/comments-test-override.yml"
tmp_site="${tmp_dir}/site"

cleanup() {
  rm -rf "${tmp_dir}"
}
trap cleanup EXIT

cat >"${tmp_override}" <<'YAML'
giscus:
  repo: alshedivat/al-folio
  repo_id: R_kgDOExample
  category: Comments
  category_id: DIC_kwDOExample
defaults:
  - scope:
      path: ""
      type: posts
    values:
      disqus_comments: true
YAML

bundle exec jekyll build --config "_config.yml,${tmp_override}" -d "${tmp_site}" >/dev/null

if ! grep -RqlF 'https://giscus.app/client.js' "${tmp_site}/blog"; then
  echo "Giscus script was not generated for any post" >&2
  exit 1
fi
if grep -RqlF 'giscus comments misconfigured' "${tmp_site}/blog"; then
  echo "unexpected giscus misconfiguration warning in generated posts" >&2
  exit 1
fi
if ! grep -RqlF 'id="disqus_thread"' "${tmp_site}/blog"; then
  echo "Disqus container was not generated for any post" >&2
  exit 1
fi
if ! grep -RqlF '.disqus.com/embed.js' "${tmp_site}/blog"; then
  echo "Disqus embed script was not generated for any post" >&2
  exit 1
fi

echo "comments integration checks passed"
