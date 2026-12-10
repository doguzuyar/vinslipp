#!/bin/bash
source ~/.profile
# Stop at the first failed step, so half-made data is never committed.
set -eo pipefail
cd ~/vinslipp

# A network blip at 04:00 (DNS down on 2026-12-09) must not cost the whole day: retry for up to an hour.
for i in {1..12}; do
    git pull --rebase --autostash && break
    [ "$i" -eq 12 ] && exit 1
    sleep 300
done

.venv/bin/python scripts/wine_cellar.py
# Ratings land in releases.json as they come; a crash keeps the ones already made.
.venv/bin/python scripts/rate_wines.py || echo "Rating step failed, unrated wines retry tomorrow"
git add data/
git diff --cached --quiet || git commit -m "chore: update Systembolaget releases"

# A failed auction run must not hold back the releases.
if RATE_CONCURRENCY=1 .venv/bin/python auction/daily_auction.py; then
    git add auction/live_wines.json auction/auction_stats.json README.md
    git diff --cached --quiet || git commit -m "chore: update auction data"
else
    # Drop its half-written files, or the pull below refuses to run and nothing is pushed.
    git checkout -- auction/live_wines.json auction/auction_stats.json README.md
    echo "Auction step failed, skipped"
fi

for i in {1..12}; do
    git pull --rebase --autostash && git push && break
    [ "$i" -eq 12 ] && exit 1
    sleep 300
done
