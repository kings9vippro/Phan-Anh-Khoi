#!/usr/bin/env python3
"""Generate a dependency-free Xcode project for the original native target only."""
import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
IOS = ROOT/'ios'
objects = {}

def uid(key):
    return hashlib.sha256(key.encode()).hexdigest()[:24].upper()

def add(key, isa, **values):
    i = uid(key)
    objects[i] = {'isa': isa, **values}
    return i

def quote(value):
    return json.dumps(value, ensure_ascii=False)

def render(value):
    if isinstance(value, dict):
        return '{\n'+''.join(f'{k if re.fullmatch(r"[A-Za-z0-9_]+", k) else quote(k)} = {render(v)};\n' for k,v in value.items())+'}'
    if isinstance(value, list):
        return '('+','.join(render(v) for v in value)+')'
    return quote(str(value))

def file(path, kind=None, **other):
    kind = kind or ('sourcecode.swift' if path.endswith('.swift') else 'text')
    return add('file:'+path, 'PBXFileReference', lastKnownFileType=kind, path=path, sourceTree='<group>', **other)

def config_list(key, settings):
    configs = []
    for mode in ('Debug','Release'):
        cfg = dict(settings)
        cfg.update(SWIFT_OPTIMIZATION_LEVEL='-Onone' if mode=='Debug' else '-O',
                   SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG' if mode=='Debug' else '',
                   DEBUG_INFORMATION_FORMAT='dwarf' if mode=='Debug' else 'dwarf-with-dsym')
        configs.append(add(key+mode,'XCBuildConfiguration', buildSettings=cfg, name=mode))
    return add(key+'Configs','XCConfigurationList',buildConfigurations=configs,defaultConfigurationIsVisible='0',defaultConfigurationName='Release')

products = []
refs = []
targets = []
app_id = uid('target:PhanAnhKhoi')
for name, directory, product_type in (
    ('PhanAnhKhoi','PhanAnhKhoi','com.apple.product-type.application'),
    ('PhanAnhKhoiTests','PhanAnhKhoiTests','com.apple.product-type.bundle.unit-test'),
    ('PhanAnhKhoiUITests','PhanAnhKhoiUITests','com.apple.product-type.bundle.ui-testing')):
    sources=[]
    for p in sorted((IOS/directory).rglob('*.swift')):
        ref=file(str(p.relative_to(IOS))); refs.append(ref)
        sources.append(add(name+str(p.relative_to(IOS)),'PBXBuildFile',fileRef=ref))
    resources=[]
    if name=='PhanAnhKhoi':
        for path,kind in [('PhanAnhKhoi/Resources/Assets.xcassets','folder.assetcatalog'),('PhanAnhKhoi/Resources/License.txt','text')]:
            ref=file(path,kind);refs.append(ref)
            resources.append(add('resource:'+path,'PBXBuildFile',fileRef=ref))
        locales=[]
        for lang in ('en','vi'):
            locales.append(file(f'PhanAnhKhoi/UI/Resources/{lang}.lproj/Localizable.strings','text.plist.strings',name=lang))
        local=add('locales','PBXVariantGroup',children=locales,name='Localizable.strings',sourceTree='<group>')
        refs.append(local);resources.append(add('localbuild','PBXBuildFile',fileRef=local))
    src=add(name+'Sources','PBXSourcesBuildPhase',buildActionMask='2147483647',files=sources,runOnlyForDeploymentPostprocessing='0')
    res=add(name+'Resources','PBXResourcesBuildPhase',buildActionMask='2147483647',files=resources,runOnlyForDeploymentPostprocessing='0')
    fw=add(name+'Frameworks','PBXFrameworksBuildPhase',buildActionMask='2147483647',files=[],runOnlyForDeploymentPostprocessing='0')
    is_app=name=='PhanAnhKhoi'
    product=add(name+'Product','PBXFileReference',explicitFileType='wrapper.application' if is_app else 'wrapper.cfbundle',includeInIndex='0',path=name+('.app' if is_app else '.xctest'),sourceTree='BUILT_PRODUCTS_DIR')
    products.append(product)
    settings={'PRODUCT_NAME':'$(TARGET_NAME)','PRODUCT_BUNDLE_IDENTIFIER':'com.phamanhkhoi.player'+('' if is_app else '.'+name.lower()),'SWIFT_VERSION':'5.0','IPHONEOS_DEPLOYMENT_TARGET':'17.0','TARGETED_DEVICE_FAMILY':'1,2','SDKROOT':'iphoneos','SUPPORTED_PLATFORMS':'iphoneos iphonesimulator','CODE_SIGN_STYLE':'Automatic','MARKETING_VERSION':'1.0.0','CURRENT_PROJECT_VERSION':'1','SWIFT_EMIT_LOC_STRINGS':'YES'}
    deps=[]
    if is_app:
        settings.update(INFOPLIST_FILE='PhanAnhKhoi/Resources/Info.plist',GENERATE_INFOPLIST_FILE='NO',ASSETCATALOG_COMPILER_APPICON_NAME='AppIcon',LD_RUNPATH_SEARCH_PATHS='$(inherited) @executable_path/Frameworks')
    else:
        settings['GENERATE_INFOPLIST_FILE']='YES'
        proxy=add(name+'Proxy','PBXContainerItemProxy',containerPortal=uid('project'),proxyType='1',remoteGlobalIDString=app_id,remoteInfo='PhanAnhKhoi')
        deps=[add(name+'Dependency','PBXTargetDependency',target=app_id,targetProxy=proxy)]
        if name=='PhanAnhKhoiTests':
            settings.update(TEST_HOST='$(BUILT_PRODUCTS_DIR)/PhanAnhKhoi.app/PhanAnhKhoi',BUNDLE_LOADER='$(TEST_HOST)')
        else:
            settings['TEST_TARGET_NAME']='PhanAnhKhoi'
    targets.append(add('target:'+name,'PBXNativeTarget',buildConfigurationList=config_list(name,settings),buildPhases=[src,fw,res],buildRules=[],dependencies=deps,name=name,productName=name,productReference=product,productType=product_type))
main=add('mainGroup','PBXGroup',children=refs+[uid('products')],sourceTree='<group>')
add('products','PBXGroup',children=products,name='Products',sourceTree='<group>')
projcfg=config_list('Project',{'CLANG_ENABLE_MODULES':'YES','SWIFT_VERSION':'5.0','ENABLE_TESTABILITY':'YES','CLANG_ENABLE_OBJC_ARC':'YES','ENABLE_USER_SCRIPT_SANDBOXING':'YES'})
add('project','PBXProject',attributes={'BuildIndependentTargetsInParallel':'YES','LastUpgradeCheck':'1600'},buildConfigurationList=projcfg,compatibilityVersion='Xcode 14.0',developmentRegion='en',hasScannedForEncodings='0',knownRegions=['en','vi','Base'],mainGroup=main,productRefGroup=uid('products'),projectDirPath='',projectRoot='',targets=targets)
project=IOS/'PhanAnhKhoi.xcodeproj';project.mkdir(exist_ok=True)
(project/'project.pbxproj').write_text('// !$*UTF8*$!\n'+render({'archiveVersion':'1','classes':{},'objectVersion':'56','objects':objects,'rootObject':uid('project')})+'\n')
scheme=project/'xcshareddata/xcschemes';scheme.mkdir(parents=True,exist_ok=True)
def reference(name):
    return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target:"+name)}" BuildableName="{name}{".app" if name=="PhanAnhKhoi" else ".xctest"}" BlueprintName="{name}" ReferencedContainer="container:PhanAnhKhoi.xcodeproj"/>'
(scheme/'PhanAnhKhoi.xcscheme').write_text('''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3"><BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>'''+''.join(f'<BuildActionEntry buildForTesting="YES" buildForRunning="{"YES" if name=="PhanAnhKhoi" else "NO"}" buildForProfiling="{"YES" if name=="PhanAnhKhoi" else "NO"}" buildForArchiving="{"YES" if name=="PhanAnhKhoi" else "NO"}" buildForAnalyzing="YES">{reference(name)}</BuildActionEntry>' for name in ('PhanAnhKhoi','PhanAnhKhoiTests','PhanAnhKhoiUITests'))+'''</BuildActionEntries></BuildAction><TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables>'''+''.join(f'<TestableReference skipped="NO">{reference(n)}</TestableReference>' for n in ('PhanAnhKhoiTests','PhanAnhKhoiUITests'))+'''</Testables></TestAction><LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">'''+reference('PhanAnhKhoi')+'''</BuildableProductRunnable></LaunchAction><ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">'''+reference('PhanAnhKhoi')+'''</BuildableProductRunnable></ProfileAction><AnalyzeAction buildConfiguration="Debug"/><ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/></Scheme>''')
print(f'Generated {project}; {len(objects)} objects')
