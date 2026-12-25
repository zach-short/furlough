export const site = {
  name: 'Furlough',
  tagline: 'App blocker for iPhone, iPad and Mac',
  description:
    'Furlough blocks distracting apps and websites on iPhone, iPad and Mac. Set daily time limits and schedules, or block apps until you scan an NFC tag.',
  appStoreURL: 'https://apps.apple.com/app/id6810006594' as string | null,
  githubURL: 'https://github.com/zach-short/furlough',
  // The notarized Developer ID build. Bump the filename (and this path) each time
  // scripts/archive-mac.sh cuts a new one — public/downloads/ keeps only the latest.
  macDownloadURL: '/downloads/Furlough-1.3.0.dmg',
  macVersion: '1.3.0',
  // MACOSX_DEPLOYMENT_TARGET in project.yml:6. Stated on /mac so nobody downloads 5 MB to
  // find out their Mac is too old.
  macMinimumOS: '15.0',
  // Cloudflare Email Routing forwards this to the real inbox — domain address, not personal.
  email: 'support@furloughapp.com',
  author: 'Zach Short',
  policyUpdated: '8 September 2026',
};
