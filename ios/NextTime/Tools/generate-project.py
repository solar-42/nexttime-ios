from pathlib import Path
import hashlib

root = Path(__file__).resolve().parents[1]
project = root / 'NextTime.xcodeproj'
(project / 'xcshareddata/xcschemes').mkdir(parents=True, exist_ok=True)
objects = {}
def define(name, body):
    objects[name] = '{ ' + body + ' };'
    return key(name)
def key(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()
def refs(items):
    return '(' + ', '.join(items) + (',' if items else '') + ')'

def configs(prefix, base):
    confs = []
    for name in ['Debug','Release']:
        settings = base.copy()
        if prefix == 'project' and name == 'Debug':
            settings.update({'SWIFT_ACTIVE_COMPILATION_CONDITIONS':'DEBUG','SWIFT_OPTIMIZATION_LEVEL':'"-Onone"','ENABLE_TESTABILITY':'YES','ONLY_ACTIVE_ARCH':'YES'})
        confs.append(define(prefix+name, f'isa = XCBuildConfiguration; name = {name}; buildSettings = {{ ' + ' '.join(f'{k} = {v};' for k,v in settings.items()) + ' };'))
    return define(prefix+'configs',f'isa = XCConfigurationList; buildConfigurations = {refs(confs)}; defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')

project_defaults = {'SDKROOT':'iphoneos','IPHONEOS_DEPLOYMENT_TARGET':'18.0','SWIFT_VERSION':'6.0','CLANG_ENABLE_MODULES':'YES'}
app_defaults = {'ASSETCATALOG_COMPILER_APPICON_NAME':'AppIcon','CODE_SIGN_STYLE':'Automatic','CURRENT_PROJECT_VERSION':'5',
    'MARKETING_VERSION':'1.0.4','GENERATE_INFOPLIST_FILE':'YES','INFOPLIST_FILE':'Info.plist','PRODUCT_BUNDLE_IDENTIFIER':'cc.solar42.nexttime',
    'PRODUCT_NAME':'NextTime','TARGETED_DEVICE_FAMILY':'1','SUPPORTED_PLATFORMS':'"iphoneos iphonesimulator"',
    'SUPPORTS_MACCATALYST':'NO','SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD':'NO','SWIFT_EMIT_LOC_STRINGS':'NO'}
package = define('package', 'isa = XCLocalSwiftPackageReference; relativePath = Core;')
product = define('product', 'isa = XCSwiftPackageProductDependency; productName = NextTimeReleaseCore;')
productBuild = define('productBuild', f'isa = PBXBuildFile; productRef = {product};')
frameworks = define('frameworks', f'isa = PBXFrameworksBuildPhase; buildActionMask = 2147483647; files = ({productBuild},); runOnlyForDeploymentPostprocessing = 0;')
app = define('app', 'isa = PBXFileReference; explicitFileType = wrapper.application; path = NextTime.app; sourceTree = BUILT_PRODUCTS_DIR;')
products = define('products', f'isa = PBXGroup; name = Products; children = ({app},); sourceTree = "<group>";')
appfolder = define('appfolder','isa = PBXFileSystemSynchronizedRootGroup; path = App; sourceTree = "<group>";')
plist = define('plist', 'isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>";')
main = define('main', f'isa = PBXGroup; children = ({appfolder}, {plist}, {products},); sourceTree = "<group>";')
sources = define('sources','isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
resources = define('resources','isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
target = define('target', f'isa = PBXNativeTarget; buildConfigurationList = {configs("app",app_defaults)}; buildPhases = ({sources}, {frameworks}, {resources},); buildRules = (); dependencies = (); fileSystemSynchronizedGroups = ({appfolder},); name = NextTime; packageProductDependencies = ({product},); productName = NextTime; productReference = {app}; productType = "com.apple.product-type.application";')
proj = define('project', f'isa = PBXProject; attributes = {{ LastUpgradeCheck = 2720; }}; buildConfigurationList = {configs("project",project_defaults)}; compatibilityVersion = "Xcode 16.0"; developmentRegion = "zh-Hans"; hasScannedForEncodings = 0; knownRegions = ("zh-Hans", Base, en,); mainGroup = {main}; packageReferences = ({package},); productRefGroup = {products}; projectDirPath = ""; projectRoot = ""; targets = ({target},);')
(project / 'project.pbxproj').write_text('// !$*UTF8*$!\n{\n archiveVersion = 1;\n classes = {};\n objectVersion = 77;\n objects = {\n' + ''.join(f'  {key(name)} = {body}\n' for name,body in objects.items()) + f' }};\n rootObject = {proj};\n}}\n')
buildable = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="NextTime.app" BlueprintName="NextTime" ReferencedContainer="container:NextTime.xcodeproj"/>'
(project / 'xcshareddata/xcschemes/NextTime.xcscheme').write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2720" version="1.7">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{buildable}</BuildActionEntry></BuildActionEntries></BuildAction>
 <TestAction buildConfiguration="Debug"/>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" useCustomWorkingDirectory="NO" launchStyle="0"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></LaunchAction>
 <ProfileAction buildConfiguration="Release"><BuildableProductRunnable runnableDebuggingMode="0">{buildable}</BuildableProductRunnable></ProfileAction>
 <AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
