#!/usr/bin/env node

import fs from 'fs';
import path from 'path';
import { fileURLToPath } from 'url';
import os from 'os';
import { execFileSync } from 'child_process';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

// Get Resolve scripts folder path based on OS (user-specific paths)
function getResolveScriptsPath() {
  const platform = os.platform();
  
  switch (platform) {
    case 'win32':
      // Windows: %appdata%/Blackmagic Design/DaVinci Resolve/Support/Fusion/Scripts/Utility
      return path.join(os.homedir(), 'AppData', 'Roaming', 'Blackmagic Design', 'DaVinci Resolve', 'Support', 'Fusion', 'Scripts', 'Utility');
    
    case 'darwin':
      // macOS: User-specific path (no sudo required)
      return path.join(os.homedir(), 'Library', 'Application Support', 'Blackmagic Design', 'DaVinci Resolve', 'Fusion', 'Scripts', 'Utility');
    
    case 'linux':
      // Linux: the per-user tree. This matches fusion_support_dir() in
      // src-tauri/src/resolve_bridge.rs and the directory the release build
      // installs into via resolve_scripts.rs, so the dev launcher lands
      // alongside the paths the app already knows about.
      //
      // Deliberately NOT /opt/resolve/Fusion/Scripts/Utility: that tree is
      // where the deb/rpm packages install the production launcher, and it is
      // root-owned in a standard install, so writing there both needs sudo and
      // races the release launcher. Resolve scans the per-user tree as well,
      // so nothing is lost by staying out of /opt.
      return path.join(os.homedir(), '.local', 'share', 'DaVinciResolve', 'Fusion', 'Scripts', 'Utility');

    default:
      console.error(`❌ Unsupported platform: ${platform}`);
      process.exit(1);
  }
}

// Placeholders that templates expect to have replaced with absolute paths.
const RESOURCES_PLACEHOLDER = '[[__AUTOSUBS_RESOURCES_FOLDER__]]';
const MAILBOX_PLACEHOLDER = '[[__AUTOSUBS_MAILBOX_DIR__]]';
const EMBEDDED_MODULES_PLACEHOLDER = '__AUTOSUBS_EMBEDDED_MODULES__';
const REPO_PATH_PLACEHOLDER = '[[__AUTOSUBS_REPO_PATH__]]';
const TEMPLATE_VERSION_PLACEHOLDER = '__AUTOSUBS_TEMPLATE_VERSION__';
const MACRO_COMP_PATH_PLACEHOLDER = '[[__AUTOSUBS_MACRO_COMP_PATH__]]';

// Name of the dev launcher (also the label shown in Resolve's Scripts menu).
const LAUNCHER_NAME = 'AutoSubs (Dev).lua';
// Startup scriptlibs that 3.10.0-era setups installed into the Scripts ROOT
// (parent of Utility). They started the bridge via fusion:Execute, which holds
// Fusion's shared script executor for the whole Resolve session and breaks
// scripted macro controls, so they are removed rather than generated. See
// Resolve-Integration/docs/resident-bridge-fusion-regression.md.
const DEV_SCRIPTLIB_NAME = 'AutoSubs (Dev).scriptlib';
const PROD_SCRIPTLIB_NAME = 'AutoSubs.scriptlib';
const CAPTION_UPDATER_NAME = 'AutoSubs - Update Caption Template.lua';
const CAPTION_COMP_NAME = 'AutoSubs Caption Template.comp';
const CAPTION_SETTING_NAME = 'AutoSubs Caption.setting';
const PROBE_NAME = 'AutoSubs Resolve Probe.lua';
const INSPECTOR_DIAGNOSTIC_NAME = 'AutoSubs Inspector Diagnostic.lua';

// Older name this script used to generate; cleaned up so contributors don't end
// up with a duplicate, stale entry in the Resolve Scripts menu.
const LEGACY_LAUNCHER_NAME = 'Testing-AutoSubs.lua';

  // On Windows, Resolve's remaining filesystem APIs are restricted and some
  // use narrow (ANSI) paths. Use the 8.3 short path for the exported bin path,
  // and embed the macro itself into the generated updater so Lua never has to
  // read the repository.
function isAsciiSafe(p) {
  for (let i = 0; i < p.length; i += 1) {
    if (p.charCodeAt(i) > 127) return false;
  }
  return true;
}

function toWindowsShortPath(longPath) {
  if (process.platform !== 'win32') return longPath;

  const escaped = longPath.replace(/'/g, "''");
  const command = [
    `Add-Type -Name Win32 -Namespace Kernel32 -MemberDefinition '[DllImport("kernel32.dll", CharSet=CharSet.Unicode)] public static extern uint GetShortPathNameW(string lpszLongPath, System.Text.StringBuilder lpszShortPath, int cchBuffer);'`,
    `$short = New-Object System.Text.StringBuilder 260`,
    `[Kernel32.Win32]::GetShortPathNameW('${escaped}', $short, $short.Capacity) | Out-Null`,
    `$short.ToString()`,
  ].join('; ');

  let shortPath;
  try {
    shortPath = execFileSync('powershell', ['-Command', command], { encoding: 'utf8' }).trim();
  } catch {
    shortPath = '';
  }

  if (shortPath && isAsciiSafe(shortPath)) {
    return shortPath;
  }
  if (isAsciiSafe(longPath)) {
    return longPath;
  }

  console.error(`❌ Repository path contains non-ASCII characters and Windows 8.3 short names are disabled or unavailable.`);
  console.error(`   Move the checkout to an ASCII-only path (e.g. C:\\AutoSubs) or enable 8.3 short names.`);
  console.error(`   Path: ${longPath}`);
  process.exit(1);
}

function luaLongString(value) {
  let level = 0;
  while (value.includes(']' + '='.repeat(level) + ']')) level += 1;
  const marker = '='.repeat(level);
  return `[${marker}[${value}]${marker}]`;
}

function buildEmbeddedModules(resourcesFolder) {
  const modulesFolder = path.join(resourcesFolder, 'modules');
  const files = fs.readdirSync(modulesFolder)
    .filter((name) => name.endsWith('.lua'))
    .sort();
  const entries = files.map((name) => {
    const moduleName = name.slice(0, -4);
    const source = fs.readFileSync(path.join(modulesFolder, name), 'utf8');
    return `    [${JSON.stringify(moduleName)}] = ${luaLongString(source)},`;
  });
  return entries.join('\n');
}

function buildCaptionComposition(macroSource) {
  const source = macroSource.trim();
  if (!source.startsWith('{') || !source.endsWith('}')) {
    throw new Error('The AutoSubs macro is not a valid Fusion settings table.');
  }

  // autosubs-macro.setting is a Fusion tools table wrapped in an outer Lua
  // table. ImportFusionComp expects a full Composition instead.
  const toolsTable = source.slice(1, -1).trim();
  const closingTools = /\n[ \t]*\}[ \t]*$/;
  if (!closingTools.test(toolsTable)) {
    throw new Error('Could not locate the AutoSubs macro tools table closing brace.');
  }

  const withMediaOut = toolsTable.replace(closingTools, [
    '        MediaOut1 = MediaOut {',
    '            Inputs = {',
    '                Index = Input { Value = "0", },',
    '                Input = Input { SourceOp = "AutoSubs", Source = "MainOutput1" },',
    '            },',
    '            ViewInfo = OperatorInfo { Pos = { 650, 0 } },',
    '        },',
    '$&',
  ].join('\n'));

  return [
    'Composition {',
    '    CurrentTime = 0,',
    '    RenderStart = 0,',
    '    RenderEnd = 149,',
    '    GlobalIn = 0,',
    '    GlobalOut = 149,',
    // Preserve the title identity found in the original media-pool caption.
    '    CustomData = { TEMPLATE_ID = "Text+" },',
    withMediaOut,
    '}',
    '',
  ].join('\n');
}

function setupResolveDev() {
  console.log('Setting up Resolve integration for development...');

  const resolvePath = getResolveScriptsPath();
  const resourcesFolder = path.join(__dirname, '..', 'src-tauri', 'resources');
  const sourceFile = path.join(resourcesFolder, LAUNCHER_NAME);
  const destFile = path.join(resolvePath, LAUNCHER_NAME);
  const captionUpdaterSource = path.join(__dirname, '..', '..', 'Resolve-Integration', 'scripts', CAPTION_UPDATER_NAME);
  const captionUpdaterDest = path.join(resolvePath, CAPTION_UPDATER_NAME);
  const captionCompDest = path.join(resolvePath, CAPTION_COMP_NAME);
  // Install the macro as a real Edit-page Fusion Title as well as the
  // composition used by the media-pool updater. Resolve only exposes a
  // macro's published InstanceInputs in the Edit Inspector when the source is
  // registered as an Edit Title; keeping this copy in the standard per-user
  // template tree restores that workflow without making Fusion the required
  // editing page.
  const captionTitlesPath = path.join(resolvePath, '..', '..', 'Templates', 'Edit', 'Titles');
  const captionSettingDest = path.join(captionTitlesPath, CAPTION_SETTING_NAME);
  // Keep a copy beside the Lua resources as well. The resident bridge uses it
  // to upgrade caption clips already on the active timeline, so a new macro
  // does not depend on Resolve choosing the newest item from duplicate bins.
  const captionCompResource = path.join(resourcesFolder, CAPTION_COMP_NAME);
  const probeSource = path.join(resourcesFolder, PROBE_NAME);
  const probeDest = path.join(resolvePath, PROBE_NAME);

  // Check if source template exists
  if (!fs.existsSync(sourceFile)) {
    console.error(`❌ Source file not found: ${sourceFile}`);
    console.error('   Make sure you are running this script from the AutoSubs-App directory.');
    process.exit(1);
  }

  // Sanity-check that the core module is present so the generated launcher will
  // actually be able to start the server (guards against a moved/partial checkout).
  const coreModule = path.join(resourcesFolder, 'modules', 'autosubs_core.lua');
  if (!fs.existsSync(coreModule)) {
    console.error(`❌ Could not find the AutoSubs Lua modules at: ${coreModule}`);
    console.error('   Make sure you are running this script from the AutoSubs-App directory.');
    process.exit(1);
  }

  // Read the template and bake the absolute resources path into it. Lua
  // long-bracket strings ([[...]]) need no escaping for Windows backslashes,
  // and filesystem paths will never contain the closing "]]" sequence.
  let launcher;
  try {
    launcher = fs.readFileSync(sourceFile, 'utf8');
  } catch (err) {
    console.error(`❌ Failed to read template: ${err.message}`);
    process.exit(1);
  }

  if (!launcher.includes(RESOURCES_PLACEHOLDER)) {
    console.error(`❌ Template is missing the expected placeholder ${RESOURCES_PLACEHOLDER}.`);
    console.error(`   File: ${sourceFile}`);
    process.exit(1);
  }

  launcher = launcher.replace(RESOURCES_PLACEHOLDER, `[[${resourcesFolder}]]`);

  // Resolve 21 Free runs Workspace scripts in a restricted Lua state. Bake the
  // mailbox path into the dev launcher just like the installed launcher does,
  // instead of relying on os.getenv("LOCALAPPDATA") inside Resolve.
  const mailboxFolder = process.platform === 'win32'
    ? path.join(process.env.LOCALAPPDATA || path.join(os.homedir(), 'AppData', 'Local'), 'com.autosubs', 'resolve-bridge')
    : path.join(os.homedir(), '.local', 'share', 'com.autosubs', 'resolve-bridge');
  if (!launcher.includes(MAILBOX_PLACEHOLDER)) {
    console.error(`❌ Template is missing the expected placeholder ${MAILBOX_PLACEHOLDER}.`);
    console.error(`   File: ${sourceFile}`);
    process.exit(1);
  }
  launcher = launcher.replace(MAILBOX_PLACEHOLDER, `[[${mailboxFolder}]]`);
  if (!launcher.includes(EMBEDDED_MODULES_PLACEHOLDER)) {
    console.error(`❌ Template is missing the expected placeholder ${EMBEDDED_MODULES_PLACEHOLDER}.`);
    console.error(`   File: ${sourceFile}`);
    process.exit(1);
  }
  launcher = launcher.replace(EMBEDDED_MODULES_PLACEHOLDER, buildEmbeddedModules(resourcesFolder));

  // Create destination directory if it doesn't exist
  try {
    fs.mkdirSync(resolvePath, { recursive: true });
    console.log(`✓ Created directory: ${resolvePath}`);
  } catch (err) {
    console.error(`❌ Failed to create Resolve scripts directory: ${err.message}`);
    console.error(`   Path: ${resolvePath}`);
    process.exit(1);
  }

  // Write the generated launcher
  try {
    fs.writeFileSync(destFile, launcher);
    const inspectorSource = fs.readFileSync(path.join(resourcesFolder, INSPECTOR_DIAGNOSTIC_NAME), 'utf8');
    const inspectorScript = inspectorSource.replace(EMBEDDED_MODULES_PLACEHOLDER,
      () => buildEmbeddedModules(resourcesFolder));
    fs.writeFileSync(path.join(resolvePath, INSPECTOR_DIAGNOSTIC_NAME), inspectorScript);
    // One-shot visibility repair uses the same loader/report writer, without
    // starting the bridge or replacing a timeline composition.
    const visibilityScript = inspectorScript
      .replace('-- One-shot, read-only inspection, independent of the resident app bridge.',
        '-- One-shot Inspector page visibility repair; text and timing are untouched.')
      .replace('local ok, report = pcall(diagnostics.inspect,',
        'local visibilityResult = diagnostics.show_pages(env.get_resolve(), module("caption_style"))\nprint(visibilityResult)\nlocal ok, report = pcall(diagnostics.inspect,')
      .replace('print(report)', 'report = visibilityResult .. "\\n" .. report\nprint(report)')
      .replace('autosubs-inspector-diagnostic.txt', 'autosubs-inspector-visibility.txt');
    fs.writeFileSync(path.join(resolvePath, 'AutoSubs Inspector Visibility.lua'), visibilityScript);
    const restoreScript = inspectorScript
      .replace('local ok, report = pcall(diagnostics.inspect,',
        'local restoreResult = diagnostics.restore_template_identity(env.get_resolve(), module("caption_style"))\nlocal ok, report = pcall(diagnostics.inspect,')
      .replace('print(report)', 'report = restoreResult .. "\\n" .. report\nprint(report)')
      .replace('autosubs-inspector-diagnostic.txt', 'autosubs-inspector-restore.txt');
    fs.writeFileSync(path.join(resolvePath, 'AutoSubs Inspector Restore.lua'), restoreScript);
    console.log(`✓ ${INSPECTOR_DIAGNOSTIC_NAME} generated successfully`);
    console.log(`✓ ${LAUNCHER_NAME} generated successfully`);
    console.log(`   Resources: ${resourcesFolder}`);
    console.log(`   Destination: ${destFile}`);
  } catch (err) {
    console.error(`❌ Failed to write ${LAUNCHER_NAME}: ${err.message}`);
    process.exit(1);
  }

  if (!fs.existsSync(captionUpdaterSource)) {
    console.error(`❌ Caption updater source file not found: ${captionUpdaterSource}`);
    process.exit(1);
  }

  if (!fs.existsSync(probeSource)) {
    console.error(`❌ Resolve probe source file not found: ${probeSource}`);
    process.exit(1);
  }
  try {
    let probe = fs.readFileSync(probeSource, 'utf8');
    probe = probe.replace('[[__AUTOSUBS_RESOURCES_FOLDER__]]', `[[${resourcesFolder}]]`);
    fs.writeFileSync(probeDest, probe);
    console.log(`✓ ${PROBE_NAME} generated successfully`);
    console.log(`   Destination: ${probeDest}`);
  } catch (err) {
    console.error(`❌ Failed to write ${PROBE_NAME}: ${err.message}`);
    process.exit(1);
  }

  // Bake the absolute repo path into the caption updater (same pattern as the
  // dev launcher). Generates a Resolve-side copy so every contributor's machine
  // points at their own checkout.
  const repoRoot = path.resolve(__dirname, '..', '..');
  const macroSourcePath = path.join(repoRoot, 'Resolve-Integration', 'autosubs-macro.setting');
  const versionSourcePath = path.join(resourcesFolder, 'modules', 'caption_template_version.lua');
  let captionUpdater;
  try {
    captionUpdater = fs.readFileSync(captionUpdaterSource, 'utf8');
  } catch (err) {
    console.error(`❌ Failed to read caption updater template: ${err.message}`);
    process.exit(1);
  }

  if (!captionUpdater.includes(REPO_PATH_PLACEHOLDER)) {
    console.error(`❌ Caption updater is missing the expected placeholder ${REPO_PATH_PLACEHOLDER}.`);
    console.error(`   File: ${captionUpdaterSource}`);
    process.exit(1);
  }

  let macroSource;
  let templateVersion;
  try {
    macroSource = fs.readFileSync(macroSourcePath, 'utf8');
    const versionSource = fs.readFileSync(versionSourcePath, 'utf8');
    const versionMatch = versionSource.match(/return\s+["']([^"']+)["']/);
    templateVersion = versionMatch?.[1];
  } catch (err) {
    console.error(`❌ Failed to read caption macro/version: ${err.message}`);
    process.exit(1);
  }

  if (!macroSource || !templateVersion) {
    console.error('❌ Caption macro or template version is empty/invalid.');
    process.exit(1);
  }
  let captionComposition;
  try {
    captionComposition = buildCaptionComposition(macroSource);
  } catch (err) {
    console.error(`❌ Failed to build the Fusion composition file: ${err.message}`);
    process.exit(1);
  }
  if (!captionUpdater.includes(TEMPLATE_VERSION_PLACEHOLDER)) {
    console.error(`❌ Caption updater is missing the expected placeholder ${TEMPLATE_VERSION_PLACEHOLDER}.`);
    process.exit(1);
  }
  if (!captionUpdater.includes(MACRO_COMP_PATH_PLACEHOLDER)) {
    console.error(`❌ Caption updater is missing the expected placeholder ${MACRO_COMP_PATH_PLACEHOLDER}.`);
    process.exit(1);
  }

  const repoPath = toWindowsShortPath(repoRoot);
  captionUpdater = captionUpdater.replace(REPO_PATH_PLACEHOLDER, `[[${repoPath}]]`);
  captionUpdater = captionUpdater.replace(TEMPLATE_VERSION_PLACEHOLDER, JSON.stringify(templateVersion));
  captionUpdater = captionUpdater.replace(MACRO_COMP_PATH_PLACEHOLDER, `[[${toWindowsShortPath(captionCompDest)}]]`);

  try {
    // Remove a previous symlink/copy first so writeFileSync always replaces it.
    fs.rmSync(captionUpdaterDest, { force: true });
    fs.writeFileSync(captionUpdaterDest, captionUpdater);
    fs.writeFileSync(captionCompDest, captionComposition);
    fs.writeFileSync(captionCompResource, captionComposition);
    fs.mkdirSync(captionTitlesPath, { recursive: true });
    fs.writeFileSync(captionSettingDest, macroSource);
    console.log(`✓ ${CAPTION_UPDATER_NAME} generated successfully`);
    console.log(`   Repo: ${repoPath}`);
    console.log(`   Destination: ${captionUpdaterDest}`);
    console.log(`✓ ${CAPTION_COMP_NAME} generated successfully`);
    console.log(`   Destination: ${captionCompDest}`);
    console.log(`✓ ${CAPTION_SETTING_NAME} installed for the Edit page`);
    console.log(`   Destination: ${captionSettingDest}`);
  } catch (err) {
    console.error(`❌ Failed to write ${CAPTION_UPDATER_NAME}: ${err.message}`);
    process.exit(1);
  }

  const scriptsRoot = path.dirname(resolvePath);

  // ── Stale artifact cleanup ────────────────────────────────────────────────
  // Resolve scans the per-user Scripts tree and, on Linux, the system one
  // (/opt/resolve/Fusion/Scripts) as independent locations, so an artifact
  // present in both is not shadowed — it is loaded twice.
  //
  // Before this script moved to the per-user tree it wrote to /opt, so a
  // checkout that ran it there, or ran it under sudo, still has a launcher
  // there. Any startup scriptlib (dev or production, either tree) is removed
  // too: it blocks Fusion's script executor for the whole session.
  const legacyRoots = process.platform === 'linux'
    ? [path.join('/opt', 'resolve', 'Fusion', 'Scripts')]
    : [];

  const staleArtifacts = [
    path.join(resolvePath, LEGACY_LAUNCHER_NAME),
    path.join(scriptsRoot, DEV_SCRIPTLIB_NAME),
    path.join(scriptsRoot, PROD_SCRIPTLIB_NAME),
  ];
  for (const root of legacyRoots) {
    staleArtifacts.push(
      path.join(root, 'Utility', LAUNCHER_NAME),
      path.join(root, DEV_SCRIPTLIB_NAME),
      path.join(root, PROD_SCRIPTLIB_NAME),
      path.join(root, 'Utility', CAPTION_UPDATER_NAME),
      path.join(root, 'Utility', LEGACY_LAUNCHER_NAME),
    );
  }

  // Removal is best-effort: /opt is root-owned in a standard install, so a
  // non-root run cannot clean it and has to say so instead.
  const blockedArtifacts = [];
  for (const artifact of staleArtifacts) {
    if (!fs.existsSync(artifact)) continue;
    try {
      fs.rmSync(artifact);
      console.log(`✓ Removed stale ${artifact}`);
    } catch {
      blockedArtifacts.push(artifact);
    }
  }

  if (blockedArtifacts.length > 0) {
    const quoted = blockedArtifacts.map((p) => `'${p}'`).join(' ');
    console.warn('\n⚠ Stale AutoSubs dev scripts could not be removed:');
    for (const artifact of blockedArtifacts) {
      console.warn(`    ${artifact}`);
    }
    console.warn('  Resolve scans that tree too; a stale launcher shows up twice in the');
    console.warn('  Scripts menu and a scriptlib there blocks Fusion scripts. Remove with:');
    console.warn(`    sudo rm -f ${quoted}`);
  }

  const menuLabel = LAUNCHER_NAME.replace(/\.lua$/, '');
  console.log(`\nStart the dev bridge once per Resolve session: Workspace → Scripts → ${menuLabel}`);
  console.log('\nEdits to the Lua modules take effect the next time you run the script.');
  console.log('Re-run `npm run setup-resolve` if you move this repository.');
}

// Run the setup
setupResolveDev();
