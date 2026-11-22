#!/usr/bin/env python3
"""Maintainer-only deterministic registry builder. Generated XML is the shipped source."""
import hashlib
import json
from pathlib import Path
import xml.etree.ElementTree as E

ROOT = Path(__file__).resolve().parents[1]
items = {}; samples = {}

def node(tag, attrs=None, *children):
    e = E.Element(tag, attrs or {})
    for c in children: e.append(c)
    return e

def slot(name=None, *children): return node('Slot', {'name':name} if name else {}, *children)
def text(value=None, classes='', bind=None): return node('Text', dict(({'bind-text':bind} if bind else {'text':value or ''}), **({'class':classes} if classes else {})))
def icon(name, classes='w-4 h-4'):
    return node('RcIcon' + ''.join(p.title() for p in name.split('-')), {'class':classes})
def write_xml(path,e):
    E.indent(e,space='  '); path.parent.mkdir(parents=True,exist_ok=True);path.write_text(E.tostring(e,encoding='unicode')+'\n')
def component(item,name,props,root,sample=None):
    # Control hosts lay out children from the top. Center the content inside the
    # full available height, including when callers override the control height.
    # Growth also fills native minimum touch heights when h-full is intrinsic.
    # Keep fixed-size choice marks/tracks intact inside a separate content row.
    for control in list(root.iter()):
        if control.tag not in ('Pressable', 'Checkable'): continue
        children = list(control)
        if len(children) == 1 and children[0].tag == 'Row' and 'bind-class' not in children[0].attrib:
            row = children[0]
            utilities = ('h-full', 'flex-1', 'items-center')
            classes = list(utilities) + [c for c in row.get('class', '').split() if c not in utilities]
            row.set('class', ' '.join(classes))
        else:
            for child in children: control.remove(child)
            control.append(node('Row', {'class': 'h-full flex-1 items-center' + (' justify-center' if name == 'RcCalendarDayButton' else '')}, *children))
    # Native motion uses shared Rust defaults; these utilities are authored defaults
    # and invocation classes remain free to override them.
    for element in root.iter():
        tag=element.tag
        if item == 'calendar' and tag == 'Text': element.set('maxLines', '1')
        if tag in ['Pressable','Checkable','TextField','TextArea']:
            if 'bind-class' in element.attrib:
                element.set('bind-class', "'transition spring-fast ' + ("+element.get('bind-class')+")")
            else: element.set('class', 'transition spring-fast '+element.get('class',''))
        if tag in ('Range','Scrollbar'):
            if 'bind-class' in element.attrib: element.set('bind-class', "'transition-value spring-fast ' + ("+element.get('bind-class')+")")
            else: element.set('class',element.get('class','')+' transition-value spring-fast')
        if tag=='Meter': element.set('class',element.get('class','')+' transition-value spring-soft')
        if tag=='Popup':
            endpoint='enter:opacity-0 exit:opacity-0 enter:scale-95 exit:scale-95 spring-fast'
            if element.get('mode')=='edge':
                side=element.get('side')
                if side: endpoint="enter:opacity-0 exit:opacity-0 enter:translate-y-full exit:translate-y-full spring"
                else:
                    element.set('bind-class',"{left:'enter:-translate-x-full exit:-translate-x-full',right:'enter:translate-x-full exit:translate-x-full',top:'enter:-translate-y-full exit:-translate-y-full',bottom:'enter:translate-y-full exit:translate-y-full'}[props.side] + ' spring'")
                    endpoint=''
            if endpoint: element.set('class',element.get('class','')+' '+endpoint)
        if tag=='Column' and element.get('show') in ['props.expanded','props.value']:
            element.set('class',element.get('class','')+' transition-size spring-fast overflow-hidden')
        if tag=='Column' and element.get('show')=='props.active':
            element.set('class',element.get('class','')+' enter:opacity-0 exit:opacity-0 spring-fast')
        if name in ['RcAccordionItem','RcCollapsible','RcCollapsibleTrigger'] and tag=='RcIconChevronDown':
            prop='props.expanded' if name=='RcAccordionItem' else 'props.value'
            element.attrib.pop('class',None)
            element.set('bind-class',"'w-4 h-4 transition-transform spring-fast ' + ("+prop+" ? 'rotate-180' : 'rotate-0')")
        if tag=='View' and 'selected:opacity-100' in element.get('class',''):
            element.set('class',element.get('class')+' transition-opacity spring-fast')

    entry=items.setdefault(item,{'files':[],'dependencies':['theme'],'minimumCore':'0.3.0','minimumNative':'0.2.0','exports':[]})
    path=f'xml/{item}/{name}.xml';
    if path not in entry['files']:entry['files'].append(path)
    if name not in entry['exports']:entry['exports'].append(name)
    e=node('Component',{'name':name,**({'props':props} if props else {})},root);write_xml(ROOT/path,e)
    samples[name]=sample if sample is not None else node(name)

def wrap(item,name,tag='Column',classes='',props='',attrs=None):
    component(item,name,props,node(tag,dict({'class':classes} if classes else {},**(attrs or {})),slot()))
def part(item,name,classes,tag='Column'): wrap(item,name,tag,classes)
def labelpart(item,name,classes='font-rc-small font-medium',props="text=''"):
    component(item,name,props,text(classes=classes,bind='props.text'))
def button(item,name='RcButton',role='button'):
    variants="{default: 'rc-button-default', secondary: 'rc-button-secondary', outline: 'rc-button-outline', ghost: 'rc-button-ghost', destructive: 'rc-button-destructive', link: 'rc-button-link'}[props.variant]"
    sizes="{default: 'h-8 px-2.5', xs: 'h-6 px-2', sm: 'h-7 px-2.5', lg: 'h-9 px-2.5', icon: 'w-8 h-8 p-2', iconXs: 'w-6 h-6 p-1', iconSm: 'w-7 h-7 p-1.5', iconLg: 'w-9 h-9 p-2'}[props.size]"
    component(item,name,"label='', variant='default', size='default', enabled=true",node('Pressable',{'bind-label':'props.label','bind-enabled':'props.enabled','role':role,'bind-class':variants+" + ' ' + "+sizes,'on-press':'emit press with event'},node('Row',{'class':'h-full items-center justify-center gap-2'},slot(None,text(bind='props.label',classes='font-rc-small font-medium')))))

def popup(item,name,mode='modal',side='bottom',dismissible=True):
    props="value=false, title='', description='', side='"+side+"', dismissible="+str(dismissible).lower()
    attrs={'mode':mode,'bind-value':'props.value','bind-label':'props.title','bind-description':'props.description','bind-side':'props.side','bind-dismissible':'props.dismissible','on-change':'emit change with event'}
    if item=='drawer':
        props+=", detents=[0.5,1], detent=0";attrs.update({'bind-detents':'props.detents','bind-detent':'props.detent','on-detentChange':'emit detentChange with event'})
    if mode=='anchored': props+=", anchor='trigger'";attrs['bind-anchor']='props.anchor'
    content=node('Column',{'class':'rc-surface p-4 gap-4'},text(bind='props.title',classes='font-rc-body font-medium'),node('Text',{'if':"props.description != ''",'bind-text':'props.description','class':'font-rc-small text-rc-muted-foreground'}),slot(),slot('footer'))
    if item in ['dropdown-menu','context-menu','navigation-menu']:
        props+=", closeOnSelect=true"
        content=node('SelectionGroup',{'bind-value':'null','mode':'focus','orientation':'vertical','activation':'manual','class':'rc-surface p-1 gap-0','on-activate':'emit selected with event; if props.closeOnSelect then emit change with {value:false} end'},slot())
    component(item,name,props,node('Popup',attrs,content))
    for suffix,classes in [('Content','gap-4'),('Header','gap-1.5'),('Footer','gap-2 justify-end'),('Title','font-rc-body font-medium'),('Description','font-rc-small text-rc-muted-foreground')]:
        if suffix in ('Title','Description'): labelpart(item,name+suffix,classes)
        else: part(item,name+suffix,classes,'Row' if suffix=='Footer' else 'Column')
    button(item,name+'Trigger','button');button(item,name+'Close','button')

# Neutral OKLCH achromatic reference mapped to sRGB; platform traits choose light/dark.
pairs={
'background':('FFFFFF','0A0A0A'),'foreground':('0A0A0A','FAFAFA'),'card':('FFFFFF','171717'),'card-foreground':('0A0A0A','FAFAFA'),
'popover':('FFFFFF','171717'),'popover-foreground':('0A0A0A','FAFAFA'),'primary':('171717','E5E5E5'),'primary-foreground':('FAFAFA','171717'),
'secondary':('F5F5F5','262626'),'secondary-foreground':('171717','FAFAFA'),'muted':('F5F5F5','262626'),'muted-foreground':('737373','A3A3A3'),
'accent':('F5F5F5','404040'),'accent-foreground':('171717','FAFAFA'),'destructive':('E7000B','FF6467'),'border':('E5E5E5','FFFFFF1A'),'input':('E5E5E5','FFFFFF26'),'ring':('A3A3A3','737373'),
'destructive-surface':('E7000B1A','FF646733'),'sidebar':('FAFAFA','171717'),'sidebar-foreground':('0A0A0A','FAFAFA')}
theme={'colors':{'rc-'+k:{'light':'#'+v[0],'dark':'#'+v[1]} for k,v in pairs.items()},'radii':{'rc-sm':6,'rc-md':8,'rc-lg':10,'rc-xl':14},'fonts':{'rc-small':14,'rc-body':16,'rc-title':18,'rc-h1':36,'rc-h2':30,'rc-h3':24,'rc-h4':20,'rc-code':14},'recipes':{}}
def recipe(name,base,**states): theme['recipes'][name]={'base':base,**states}
recipe('rc-surface',{'background':'rc-popover','foreground':'rc-popover-foreground','borderColor':'rc-border','borderWidth':1,'radius':'rc-xl'})
for variant,bg,fg,border in [('default','primary','primary-foreground',None),('secondary','secondary','secondary-foreground',None),('outline','background','foreground','border'),('ghost',None,'foreground',None),('destructive','destructive-surface','destructive',None),('link',None,'primary',None)]:
    base={'foreground':'rc-'+fg,'radius':'rc-md','font':'rc-small','weight':'medium'}
    if bg:base['background']='rc-'+bg
    if border:base.update(borderColor='rc-'+border,borderWidth=1)
    recipe('rc-button-'+variant,base,pressed={'opacity':0.8},focused={'borderColor':'rc-ring','borderWidth':2},disabled={'opacity':0.5})
recipe('rc-input',{'background':'rc-background','foreground':'rc-foreground','borderColor':'rc-input','borderWidth':1,'radius':'rc-md','font':'rc-small'},focused={'borderColor':'rc-ring','borderWidth':2},invalid={'borderColor':'rc-destructive','borderWidth':2},disabled={'opacity':0.5})
recipe('rc-choice',{'background':'rc-background','foreground':'rc-foreground','borderColor':'rc-input','borderWidth':1,'radius':'rc-sm'},selected={'background':'rc-primary','foreground':'rc-primary-foreground'},focused={'borderColor':'rc-ring','borderWidth':2},disabled={'opacity':0.5})
recipe('rc-item',{'foreground':'rc-foreground','radius':'rc-sm','font':'rc-small'},selected={'background':'rc-accent','foreground':'rc-accent-foreground'},focused={'background':'rc-accent'},disabled={'opacity':0.5})
(ROOT/'themes/neutral.json').write_text(json.dumps(theme,indent=2)+'\n')
component('theme','RcTheme',"motion='system'",node('Theme',{'bind-motion':'props.motion','bind-tokens':json.dumps(theme,separators=(',',':'))},node('Column',{'class':'flex-1 min-h-0 bg-rc-background text-rc-foreground gap-4'},slot())))
items['theme']['dependencies']=[];items['theme']['files']+=['themes/neutral.json','licenses/SHADCN.txt','LICENSE','NOTICE']

button('button')
wrap('button-group','RcButtonGroup','Row','items-center gap-0')
labelpart('button-group','RcButtonGroupText');component('button-group','RcButtonGroupSeparator','',node('Divider',{'orientation':'vertical','class':'bg-rc-border h-6'}))
wrap('card','RcCard',classes='bg-rc-card text-rc-card-foreground border border-rc-border rounded-rc-xl p-4 gap-4')
for suffix,cls,tag in [('Header','gap-1.5','Column'),('Content','gap-4','Column'),('Footer','items-center gap-2','Row'),('Action','items-center','Row')]:part('card','RcCard'+suffix,cls,tag)
labelpart('card','RcCardTitle','font-rc-body font-medium');labelpart('card','RcCardDescription','font-rc-small text-rc-muted-foreground')
for item,name,tag in [('input','RcInput','TextField'),('textarea','RcTextarea','TextArea')]:
    attrs={'bind-value':'props.value','bind-label':'props.label','bind-placeholder':'props.placeholder','bind-autocorrect':'props.autocorrect','presentation':'editor','bind-enabled':'props.enabled','bind-validationMessage':'props.validationMessage','class':'rc-input px-3 h-8' if tag=='TextField' else 'rc-input px-3 py-2','on-change':'emit change with event'}
    props="value='', label='', placeholder='', enabled=true, validationMessage=null, autocorrect=true"
    if tag=='TextField':attrs.update({'bind-secure':'props.secure','bind-keyboard':'props.keyboard','bind-contentType':'props.contentType','on-submit':'emit submit with event'});props+=", secure=false, keyboard='default', contentType='none'"
    component(item,name,props,node(tag,attrs))
wrap('input-group','RcInputGroup','Row','items-center rc-input gap-2 px-3')
part('input-group','RcInputGroupAddon','items-center gap-2 text-rc-muted-foreground','Row');labelpart('input-group','RcInputGroupText','font-rc-small text-rc-muted-foreground');button('input-group','RcInputGroupButton')
for alias,target,dep in [('RcInputGroupInput','RcInput','input'),('RcInputGroupTextarea','RcTextarea','textarea')]:
    component('input-group',alias,"value='', label='', placeholder='', enabled=true",node(target,{'bind-value':'props.value','bind-label':'props.label','bind-placeholder':'props.placeholder','bind-enabled':'props.enabled','class':'border-0 bg-rc-background','on-change':'emit change with event'}));items['input-group']['dependencies'].append(dep)
component('label','RcLabel',"text='', target=''",node('Text',{'bind-text':'props.text','bind-target':'props.target','class':'font-rc-small font-medium'}))
for n,c,t in [('RcField','gap-2','Column'),('RcFieldSet','gap-6','Column'),('RcFieldGroup','gap-6','Column'),('RcFieldContent','gap-1','Column')]:part('field',n,c,t)
for n,c in [('RcFieldLabel','font-rc-small font-medium'),('RcFieldTitle','font-rc-small font-medium'),('RcFieldLegend','font-rc-body font-semibold'),('RcFieldDescription','font-rc-small text-rc-muted-foreground'),('RcFieldError','font-rc-small text-rc-destructive')]:labelpart('field',n,c)
component('field','RcFieldSeparator','',node('Divider',{'class':'bg-rc-border'}))
component('input-otp','RcInputOTP',"value='', label='Verification code', length=6, pattern='numeric', enabled=true, gap=8, radius=6, validationMessage=null, cells=null",node('RcNativeOTP',{'bind-'+k:'props.'+k for k in ['value','label','length','pattern','enabled','gap','radius','validationMessage']}|{'on-change':'emit change with event','on-complete':'emit complete with event','class':'text-rc-foreground'},node('Row',{'class':'gap-2 items-center'},slot(None,node('For',{'each':'cell','in':'props.cells ?? '+str([list(range(i)) for i in range(13)])+'[props.length]','key':'cell'},node('View',{'part':'otp-slot','class':'w-8 h-8 border border-rc-input rounded-rc-md bg-rc-background'}))))))
for item,name,role in [('checkbox','RcCheckbox','checkbox'),('switch','RcSwitch','switch'),('toggle','RcToggle','toggle')]:
    if item=='switch':
        content=node('Row',{'bind-class':"'rounded-full w-8 h-5 p-0.5 transition-colors spring-fast ' + (props.value ? 'bg-rc-primary' : 'bg-rc-input')"},node('View',{'bind-class':"'w-4 h-4 rounded-full bg-rc-background transition-transform spring-fast ' + (props.value ? 'translate-inline-3' : 'translate-inline-0')"}))
    elif item=='checkbox':content=node('Overlay',{'class':'w-4 h-4 rounded-rc-sm border border-rc-input'},node('View',{'bind-class':"'w-4 h-4 bg-rc-primary rounded-rc-sm transition-opacity spring-fast ' + (props.value != false ? 'opacity-100' : 'opacity-0')"}),node('RcIconCheck',{'show':'props.value == true','class':'w-4 h-4 text-rc-primary-foreground enter:opacity-0 exit:opacity-0 enter:scale-75 exit:scale-75 spring-fast'}),node('RcIconMinus',{'show':'props.value == null','class':'w-4 h-4 text-rc-primary-foreground enter:opacity-0 exit:opacity-0 enter:scale-75 exit:scale-75 spring-fast'}))
    else:content=node('Row',{'class':'items-center justify-center px-3 gap-2'},slot(None,text(bind='props.label')))
    component(item,name,"value=false, label='', enabled=true, validationMessage=null",node('Checkable',{'bind-value':'props.value','bind-label':'props.label','bind-enabled':'props.enabled','bind-validationMessage':'props.validationMessage','role':role,'class':'rc-item' if item=='toggle' else 'disabled:opacity-50','on-change':'emit change with event'},content))
for item,name in [('radio-group','RcRadioGroup'),('toggle-group','RcToggleGroup'),('tabs','RcTabs')]:
    component(item,name,"value=null, mode='single', orientation='horizontal', label='', activation='automatic'",node('SelectionGroup',{'bind-value':'props.value','bind-mode':'props.mode','bind-orientation':'props.orientation','bind-activation':'props.activation','bind-label':'props.label','class':'gap-2','on-change':'emit change with event'},slot()))
    suffix='Trigger' if item=='tabs' else 'Item'
    component(item,name+suffix,"value, selected=false, label='', enabled=true",node('Pressable',{'bind-itemValue':'props.value','bind-selected':'props.selected','bind-label':'props.label','bind-enabled':'props.enabled','role':'tab' if item=='tabs' else 'button','class':'rc-item px-3 py-2','on-press':'emit press with event'},node('Row',{'class':'gap-2 items-center' + (' justify-center' if item=='tabs' else '')},slot(None,text(bind='props.label')))),node(name+suffix,{'value':'example'}))
    if item=='tabs':part(item,'RcTabsList','bg-rc-muted rounded-rc-lg p-1 gap-1','Row');component(item,'RcTabsContent',"active=false",node('Column',{'show':'props.active','class':'gap-4'},slot()))
component('radio-group','RcRadioGroupItem',"value, selected=false, label='', enabled=true",node('Pressable',{'bind-itemValue':'props.value','bind-selected':'props.selected','bind-label':'props.label','bind-enabled':'props.enabled','role':'radio','class':'disabled:opacity-50','on-press':'emit press with event'},node('Overlay',{'class':'w-4 h-4 rounded-full border border-rc-input items-center justify-center'},node('View',{'class':'w-2 h-2 rounded-full bg-rc-primary opacity-0 selected:opacity-100'}))),node('RcRadioGroupItem',{'value':'example'}))
component('slider','RcSlider',"value=0, label='Value', min=0, max=100, step=1, enabled=true",node('Range',{'bind-'+k:'props.'+k for k in ['value','label','min','max','step','enabled']}|{'class':'text-rc-primary','on-change':'emit change with event'}))
component('progress','RcProgress',"value=null, min=0, max=100, label='Progress'",node('Meter',{'bind-'+k:'props.'+k for k in ['value','min','max','label']}|{'class':'bg-rc-secondary text-rc-primary rounded-full'}))
component('spinner','RcSpinner',"label='Loading'",node('Icon',{'bind-paths':"['M12 3a9 9 0 1 0 9 9']",'bind-label':'props.label','class':'w-4 h-4 animate-spin text-rc-foreground'}))
wrap('skeleton','RcSkeleton','View','bg-rc-muted rounded-rc-md h-4 animate-pulse')
component('separator','RcSeparator',"orientation='horizontal', decorative=true",node('Divider',{'bind-orientation':'props.orientation','bind-decorative':'props.decorative','class':'bg-rc-border'}))
component('direction','RcDirection',"value='ltr'",node('Direction',{'bind-value':'props.value'},node('Column',{},slot())))
component('aspect-ratio','RcAspectRatio',"ratio='video'",node('Overlay',{'bind-class':"{square:'aspect-square', video:'aspect-video'}[props.ratio] + ' overflow-hidden'"},slot()))
component('badge','RcBadge',"label='', variant='default'",node('Row',{'bind-class':"{default:'rc-button-default', secondary:'rc-button-secondary', outline:'rc-button-outline', destructive:'rc-button-destructive'}[props.variant] + ' rounded-full px-2 py-0.5 items-center gap-1'"},slot(None,text(bind='props.label',classes='font-rc-small font-medium'))))
wrap('alert','RcAlert',classes='border border-rc-border rounded-rc-lg p-4 gap-1 text-rc-foreground')
labelpart('alert','RcAlertTitle','font-rc-small font-medium');labelpart('alert','RcAlertDescription','font-rc-small text-rc-muted-foreground')
for item,name,mode,side,dismissible in [('dialog','RcDialog','modal','bottom',True),('alert-dialog','RcAlertDialog','modal','bottom',False),('popover','RcPopover','anchored','bottom',True),('sheet','RcSheet','edge','right',True),('drawer','RcDrawer','edge','bottom',True)]:popup(item,name,mode,side,dismissible)
button('alert-dialog','RcAlertDialogAction');button('alert-dialog','RcAlertDialogCancel')
for item,name in [('collapsible','RcCollapsible')]:
    component(item,name,"value=false, label=''",node('Column',{'class':'gap-0'},node('Pressable',{'bind-label':'props.label','bind-expanded':'props.value','class':'rc-item py-2.5','on-press':'emit change with {value: not props.value}'},node('Row',{'class':'justify-between items-center gap-2'},slot('trigger',text(bind='props.label',classes='font-rc-small font-medium')),icon('chevron-down'))),node('Column',{'show':'props.value','class':'gap-2 pt-2 pb-2.5'},slot())))
    component(item,name+'Content',"expanded=false",node('Column',{'show':'props.expanded','class':'gap-2 pb-2.5'},slot()))
    component(item,name+'Trigger',"value=false, label='', enabled=true",node('Pressable',{'bind-label':'props.label','bind-expanded':'props.value','bind-enabled':'props.enabled','class':'rc-item py-2.5','on-press':'emit change with {value: not props.value}'},node('Row',{'class':'justify-between gap-2'},slot(None,text(bind='props.label')),icon('chevron-down'))))
component('accordion','RcAccordion',"value=null, mode='single', required=false, items=[]",node('Column',{'class':'gap-0'},slot(None,node('For',{'each':'item','in':'props.items','key':'item.id'},node('RcAccordionItem',{'bind-value':'item.id','bind-expanded':"(props.mode == 'single' and props.value == item.id) or (props.mode == 'multiple' and item.id in props.value)",'bind-label':'item.label','bind-enabled':'item.enabled ?? true','on-change':'call uiSelection.change with {value:props.value,item:item.id,mode:props.mode,required:props.required} into next; emit change with {value:next}'},text(bind='item.content',classes='font-rc-small'))))))
component('accordion','RcAccordionItem',"value=null, expanded=false, label='', enabled=true",node('Column',{'class':'border border-rc-border gap-0'},node('Pressable',{'bind-label':'props.label','bind-expanded':'props.expanded','bind-enabled':'props.enabled','class':'rc-item py-2.5','on-press':'emit change with {value:props.value,expanded:not props.expanded}'},node('Row',{'class':'justify-between items-center gap-2'},slot('trigger',text(bind='props.label',classes='font-rc-small font-medium')),icon('chevron-down'))),node('Column',{'show':'props.expanded','class':'gap-2 pb-2.5'},slot())))
component('accordion','RcAccordionTrigger',"value=false, label='', enabled=true",node('RcCollapsibleTrigger',{'bind-value':'props.value','bind-label':'props.label','bind-enabled':'props.enabled','on-change':'emit change with event'},slot()));items['accordion']['dependencies'].append('collapsible')
component('accordion','RcAccordionContent',"expanded=false",node('Column',{'show':'props.expanded','class':'gap-2 pb-2.5'},slot()))
component('avatar','RcAvatar',"source='', label='', fallback='?'",node('Overlay',{'state':"{loaded:false}",'class':'w-10 h-10 rounded-full overflow-hidden bg-rc-muted'},node('Text',{'show':'not loaded','bind-text':'props.fallback','class':'font-rc-small text-center'}),node('Image',{'if':"props.source != ''",'placeholder':'none','bind-source':'props.source','bind-label':'props.label','fit':'cover','class':'w-10 h-10','on-load':'set loaded to event.success'})))
component('avatar','RcAvatarImage',"source, label=''",node('Image',{'bind-source':'props.source','bind-label':'props.label','fit':'cover','class':'rounded-full w-10 h-10','on-load':'emit load with event'}),node('RcAvatarImage',{'source':'https://example.com/avatar.png'}))
labelpart('avatar','RcAvatarFallback','font-rc-small text-center bg-rc-muted rounded-full p-2');part('avatar','RcAvatarGroup','gap-0','Row');labelpart('avatar','RcAvatarGroupCount')
for item,prefix in [('empty','RcEmpty'),('item','RcItem'),('attachment','RcAttachment'),('bubble','RcBubble'),('marker','RcMarker'),('message','RcMessage')]:
    part(item,prefix,{'empty':'items-center justify-center p-6 gap-3','item':'border border-rc-border rounded-rc-lg p-4 gap-3','attachment':'border border-rc-border rounded-rc-lg p-3 gap-2','bubble':'bg-rc-muted rounded-rc-xl p-3 gap-2','marker':'items-center gap-1','message':'gap-2'}[item])
    for suffix,cls,tag in [('Header','gap-1','Column'),('Content','gap-2','Column'),('Footer','gap-2 items-center','Row'),('Actions','gap-2 items-center','Row'),('Media','items-center justify-center','Row')]:part(item,prefix+suffix,cls,tag)
    labelpart(item,prefix+'Title','font-rc-small font-medium');labelpart(item,prefix+'Description','font-rc-small text-rc-muted-foreground')
component('message','RcMessageText',"text='', runs=[]",node('RichText',{'bind-text':'props.text','bind-runs':'props.runs','class':'font-rc-body text-rc-foreground','on-link':'emit link with event'}))
button('message','RcMessageAction');button('attachment','RcAttachmentRemove')
component('attachment','RcAttachmentPreview',"source, label=''",node('Image',{'bind-source':'props.source','bind-label':'props.label','fit':'cover','class':'w-16 h-16 rounded-rc-md'}),node('RcAttachmentPreview',{'source':'https://example.com/file.png'}))
wrap('breadcrumb','RcBreadcrumb','Row','items-center gap-1 text-rc-muted-foreground');part('breadcrumb','RcBreadcrumbList','items-center gap-1','Row');part('breadcrumb','RcBreadcrumbItem','items-center gap-1','Row');button('breadcrumb','RcBreadcrumbLink','link');labelpart('breadcrumb','RcBreadcrumbPage');component('breadcrumb','RcBreadcrumbSeparator','',icon('chevron-right'));component('breadcrumb','RcBreadcrumbEllipsis','',icon('ellipsis'))
wrap('pagination','RcPagination','Row','items-center justify-center gap-1');part('pagination','RcPaginationContent','items-center gap-1','Row');part('pagination','RcPaginationItem','items-center','Row');button('pagination','RcPaginationLink');button('pagination','RcPaginationPrevious');button('pagination','RcPaginationNext');component('pagination','RcPaginationEllipsis','',icon('ellipsis'))
component('scroll-area','RcScrollArea',"axis='vertical', label='Scroll area'",node('Overlay',{'state':'{metrics:{offset:0,content:1,viewport:1}}','class':'justify-end items-end'},node('Scroll',{'ref':'viewport','bind-axis':'props.axis','bind-label':'props.label','indicators':'false','class':'w-full h-full','on-scroll.latest':'set metrics to event'},node('Column',{'class':'gap-2'},slot())),node('RcScrollBar',{'if':'metrics.content > metrics.viewport','bind-axis':'props.axis','bind-value':'metrics.offset / (metrics.content - metrics.viewport)','bind-thumbFraction':'metrics.viewport / metrics.content','on-change':"if props.axis == 'vertical' then call refs.viewport.scrollTo with {y:event.value*(metrics.content-metrics.viewport)} into result else call refs.viewport.scrollTo with {x:event.value*(metrics.content-metrics.viewport)} into result end"})))
component('scroll-area','RcScrollBar',"axis='vertical', value=0, thumbFraction=1, label='Scroll position'",node('Scrollbar',{'bind-axis':'props.axis','bind-value':'props.value','bind-thumbFraction':'props.thumbFraction','bind-label':'props.label','bind-class':"{vertical:'w-11 h-full',horizontal:'h-11 w-full'}[props.axis] + ' text-rc-border rounded-full'",'on-change':'emit change with event'}))
component('carousel','RcCarousel',"value=0, label='Carousel'",node('Scroll',{'axis':'horizontal','paging':'true','pageExtent':'viewport','bind-page':'props.value','bind-label':'props.label','class':'h-64','on-pageChange':'emit change with {value: event.index, count:event.count}'},node('Row',{'class':'gap-0'},slot())))
part('carousel','RcCarouselContent','gap-0','Row');part('carousel','RcCarouselItem','w-full h-64','Column');button('carousel','RcCarouselPrevious');button('carousel','RcCarouselNext')
component('message-scroller','RcMessageScroller',"label='Messages', follow='end'",node('Column',{'state':'{atEnd:true}','class':'flex-1 gap-2'},node('Scroll',{'ref':'viewport','axis':'vertical','bind-label':'props.label','bind-follow':'props.follow','class':'flex-1','on-scroll.latest':'set atEnd to event.atEnd'},node('Column',{'class':'gap-4'},slot())),node('RcButton',{'show':'not atEnd','label':'Jump to latest','variant':'outline','on-press':'call refs.viewport.scrollTo with {edge:\'end\'} into result; set atEnd to true'})));items['message-scroller']['dependencies'].append('button');button('message-scroller','RcMessageScrollerScrollToBottom')
# Choice lists are controlled; values and labels remain server-owned. Querying is local via package service.
for item,name in [('select','RcSelect'),('combobox','RcCombobox'),('command','RcCommand')]:
    component(item,name,"value=null, items=[], label='Choose', placeholder='Search', searchable=true",node('Column',{'state':"{query:'', matches:props.items}",'class':'rc-surface p-1 gap-1'},node('TextField',{'if':'props.searchable','presentation':'editor','bind-label':'props.label','bind-placeholder':'props.placeholder','model':'query','class':'border-0 p-2','on-change.latest':'call uiQuery.match with {query:event.value, items:props.items} into result; set matches to result'}),node('SelectionGroup',{'bind-value':'props.value','mode':'single','orientation':'vertical','bind-label':'props.label','class':'gap-0','on-change':'emit change with event'},node('For',{'each':'option','in':'matches','key':'option.id'},node('Pressable',{'bind-label':'option.label','bind-itemValue':'option.id','bind-selected':'props.value == option.id','bind-enabled':'option.enabled ?? true','class':'rc-item px-2 py-1.5','on-press':'emit selected with {value:option.id,label:option.label}'},node('Row',{'class':'gap-2 items-center'},text(bind='option.label',classes='font-rc-small'),node('RcIconCheck',{'show':'props.value == option.id','class':'w-4 h-4'}))))),node('Column',{'if':'matches == []','class':'p-4'},slot('empty',text('No results',classes='font-rc-small text-rc-muted-foreground text-center')))))
    for suffix in ['Content','List','Group']:part(item,name+suffix,'gap-1')
    labelpart(item,name+'Label','font-rc-small text-rc-muted-foreground');labelpart(item,name+'Empty','font-rc-small text-rc-muted-foreground p-4 text-center');button(item,name+'Trigger');button(item,name+'Item')
    component(item,name+'Separator','',node('Divider',{'class':'bg-rc-border'}))
    if item=='command':labelpart(item,name+'Shortcut','font-rc-small text-rc-muted-foreground')
# Native selection remains controlled; the trigger/overlay are editable XML.
for item,name in [('select','RcSelect'),('combobox','RcCombobox')]:
    component(item,name,"value=null, valueLabel=null, items=[], label='Choose', placeholder='Select an option', enabled=true",node('Column',{'state':'{open:false, chosen:{id:props.value,label:props.valueLabel}}','class':'gap-1'},node('Pressable',{'ref':'trigger','bind-label':'props.label','bind-enabled':'props.enabled','bind-expanded':'open','class':'rc-button-outline px-3 h-8','on-press':'set open to not open'},node('Row',{'class':'items-center justify-between gap-2'},node('Text',{'if':'chosen.id == props.value and chosen.label != null','bind-text':'chosen.label','class':'font-rc-small'}),node('Text',{'if':"(chosen.id != props.value or chosen.label == null) and (props.valueLabel != null or props.value == null or props.items == [])",'bind-text':'props.valueLabel ?? props.placeholder','class':'font-rc-small text-rc-muted-foreground'}),node('For',{'each':'option','in':'props.items','key':'option.id'},node('Text',{'if':'option.id == props.value and props.valueLabel == null and (chosen.id != props.value or chosen.label == null)','bind-text':'option.label','class':'font-rc-small'})),icon('chevrons-up-down' if item=='combobox' else 'chevron-down'))),node('Popup',{'mode':'anchored','anchor':'trigger','model':'open','bind-label':'props.label'},node('RcCommand',{'bind-value':'props.value','bind-items':'props.items','bind-label':'props.label','bind-searchable':'true' if item=='combobox' else 'false','on-change':'emit change with event; set open to false','on-selected':'set chosen to {id:event.value,label:event.label}'}))))
    items[item]['dependencies'].append('command')
# Menus compose reusable presentation/content and explicit-controlled submenu surfaces.
for item,name in [('dropdown-menu','RcDropdownMenu'),('context-menu','RcContextMenu'),('navigation-menu','RcNavigationMenu')]:
    popup(item,name,'anchored')
    component(item,name+'Item',"label='', value=null, selected=false, enabled=true, variant='default'",node('Pressable',{'bind-label':'props.label','bind-itemValue':'props.value','bind-selected':'props.selected','bind-enabled':'props.enabled','role':'menuitem','bind-class':"'rc-item px-2 py-1.5 ' + {destructive:'text-rc-destructive',default:'text-rc-foreground'}[props.variant]",'on-press':'emit press with event'},node('Row',{'class':'gap-2 items-center'},slot(None,text(bind='props.label')))))
    labelpart(item,name+'Label');labelpart(item,name+'Shortcut','font-rc-small text-rc-muted-foreground');component(item,name+'Separator','',node('Divider',{'class':'bg-rc-border'}));part(item,name+'Group','gap-1')
    if item=='context-menu':component(item,name+'Area',"enabled=true",node('Gesture',{'kind':'longPress','bind-enabled':'props.enabled','on-gesture':'if event.phase == \'began\' then emit open with event end'},node('Column',{},slot())))
    popup(item,name+'Sub','anchored');button(item,name+'SubTrigger')
# Calendar projection is generated by uiCalendar.page. Initial projection is provided in portable server data.
component('calendar','RcCalendar',"page, value=null, locale='en_US', weekStart=0, mode='single', today=null, min=null, max=null",node('Column',{'state':'{monthPage:props.page}','bind-key':"props.page.month ?? 'initial'",'class':'p-2 gap-2'},node('Row',{'class':'items-center justify-between'},node('RcButton',{'label':'Previous month','bind-enabled':'monthPage.canPrevious ?? true','variant':'ghost','size':'icon','on-press':'call uiCalendar.page with {month:monthPage.previousMonth, locale:props.locale, weekStart:props.weekStart, today:props.today, min:props.min, max:props.max} into result; set monthPage to result'},icon('chevron-left')),text(bind='monthPage.title',classes='font-rc-small font-medium'),node('RcButton',{'label':'Next month','bind-enabled':'monthPage.canNext ?? true','variant':'ghost','size':'icon','on-press':'call uiCalendar.page with {month:monthPage.nextMonth, locale:props.locale, weekStart:props.weekStart, today:props.today, min:props.min, max:props.max} into result; set monthPage to result'},icon('chevron-right'))),node('Grid',{'columns':'7','gap':'0'},node('For',{'each':'weekday','in':'monthPage.weekdays','key':'weekday.id'},text(bind='weekday.label',classes='font-rc-small text-center text-rc-muted-foreground'))),node('SelectionGroup',{'bind-value':'null','mode':'focus','orientation':'grid','columns':'7','activation':'manual','on-activate':'call uiSelection.change with {value:props.value,item:event.value,mode:props.mode} into result; emit change with {value:result}'},node('Grid',{'columns':'7','gap':'0'},node('For',{'each':'day','in':'monthPage.days','key':'day.id'},node('Pressable',{'bind-label':'day.label','bind-itemValue':'day.date','bind-selected':"(props.mode == 'single' and props.value == day.date) or (props.mode == 'multiple' and day.date in props.value) or (props.mode == 'range' and props.value != null and props.value.start != null and day.date >= props.value.start and day.date <= (props.value['end'] ?? props.value.start))",'bind-enabled':'not day.disabled','class':'rc-item p-1'},node('Row',{'class':'items-center justify-center'},node('Text',{'if':'not day.outside','bind-text':'day.text','class':'font-rc-small text-center'}),node('Text',{'if':'day.outside','bind-text':'day.text','class':'font-rc-small text-center text-rc-muted-foreground'}))))))));items['calendar']['dependencies'].append('button')
component('date-picker','RcDatePicker',"page, value=null, label='Pick a date', mode='single'",node('Column',{'state':'{open:false}'},node('RcButton',{'ref':'trigger','bind-label':'props.label','variant':'outline','on-press':'set open to true'},icon('calendar'),text(bind='props.label',classes='font-rc-small')),node('RcPopover',{'model':'open','anchor':'trigger','title':'Choose date'},node('RcCalendar',{'bind-value':'props.value','bind-page':'props.page','bind-mode':'props.mode','on-change':"emit change with event; if props.mode != 'range' or event.value['end'] != null then set open to false end"}))));items['date-picker']['dependencies']+=['button','popover','calendar']
component('sidebar','RcSidebar',"value='expanded', label='Sidebar'",node('Column',{'bind-label':'props.label','show':"props.value != 'hidden'",'bind-class':"{expanded:'w-64 p-3',icon:'w-12 p-1',hidden:'w-0'}[props.value] + ' bg-rc-sidebar text-rc-sidebar-foreground gap-4'"},slot()))
for suffix,cls,tag in [('Header','gap-2','Column'),('Content','gap-4','Column'),('Footer','gap-2','Column'),('Group','gap-1','Column'),('GroupContent','gap-1','Column'),('Menu','gap-1','Column'),('MenuItem','gap-1','Column'),('MenuSub','ps-4 gap-1','Column'),('Provider','gap-0','Row'),('Inset','flex-1 gap-4','Column')]:part('sidebar','RcSidebar'+suffix,cls,tag)
labelpart('sidebar','RcSidebarGroupLabel','font-rc-small text-rc-muted-foreground');button('sidebar','RcSidebarMenuButton');button('sidebar','RcSidebarTrigger');button('sidebar','RcSidebarMenuAction');component('sidebar','RcSidebarSeparator','',node('Divider',{'class':'bg-rc-border'}))
component('table','RcTable',"columns=3, label=''",node('Column',{'semantics':'table','bind-columns':'props.columns','bind-label':'props.label','class':'gap-0'},slot()))
part('table','RcTableHeader','gap-0');part('table','RcTableBody','gap-0');part('table','RcTableFooter','bg-rc-muted gap-0')
component('table','RcTableRow',"",node('Grid',{'semantics':'row','class':'border border-rc-border py-2'},slot()))
# Explicit columns belong to RcTable. Every row inherits that scoped track count.
component('table','RcTableHead',"text=''",node('Text',{'bind-text':'props.text','semantics':'columnHeader','class':'font-rc-small font-medium px-2'}))
component('table','RcTableCell',"text=''",node('Text',{'bind-text':'props.text','semantics':'cell','class':'font-rc-small px-2'}))
labelpart('table','RcTableCaption','font-rc-small text-rc-muted-foreground py-4 text-center')
component('resizable','RcResizable',"value=50, label='Panel size', min=10, max=90, orientation='horizontal'",node('Split',{'bind-'+k:'props.'+k for k in ['value','label','min','max','orientation']}|{'class':'h-64','on-change':'emit change with event'},node('Column',{'class':'overflow-hidden'},slot('first')),node('Column',{'class':'items-center justify-center'},slot('handle',node('View',{'class':'bg-rc-border w-0.5 h-8 rounded-full'}))),node('Column',{'class':'overflow-hidden'},slot('second'))))
part('resizable','RcResizablePanel','flex-1 gap-2')
component('resizable','RcResizableHandle','',node('Column',{'class':'items-center justify-center'},node('View',{'class':'w-0.5 h-8 bg-rc-border'})))
component('resizable','RcResizablePanelGroup',"value=50, label='Panel size', min=10, max=90, orientation='horizontal'",node('RcResizable',{'bind-'+k:'props.'+k for k in ['value','label','min','max','orientation']}|{'on-change':'emit change with event'},node('Fill',{'slot':'first'},slot('first')),node('Fill',{'slot':'second'},slot('second')),node('Fill',{'slot':'handle'},slot('handle'))))
component('toast','RcToast',"value=false, title='', description='', duration=5000, paused=false",node('Popup',{'bind-value':'props.value','mode':'notification','side':'bottom','bind-label':'props.title','on-change':'emit change with event'},node('Column',{'class':'rc-surface p-4 gap-2'},node('Text',{'bind-text':'props.title','live':'polite','class':'font-rc-small font-semibold'}),text(bind='props.description',classes='font-rc-small text-rc-muted-foreground'),slot(),node('RcNativeTimer',{'bind-value':'props.value','bind-duration':'props.duration','bind-paused':'props.paused','on-change':'emit change with event'}))))
for suffix,c,t in [('Viewport','gap-2','Column'),('Provider','gap-2','Column'),('Content','gap-2','Column')]:part('toast','RcToast'+suffix,c,t)
labelpart('toast','RcToastTitle');labelpart('toast','RcToastDescription','font-rc-small text-rc-muted-foreground');button('toast','RcToastAction');button('toast','RcToastClose')
component('questionnaire','RcQuestionnaire',"title='', description='', value=null",node('Column',{'class':'gap-6'},text(bind='props.title',classes='font-rc-title font-semibold'),text(bind='props.description',classes='font-rc-small text-rc-muted-foreground'),slot(),node('Row',{'class':'justify-end gap-2'},slot('actions'))))
part('questionnaire','RcQuestionnaireQuestion','gap-3');button('questionnaire','RcQuestionnaireNext');button('questionnaire','RcQuestionnairePrevious')
for suffix,cls in [('H1','font-rc-h1 font-bold'),('H2','font-rc-h2 font-semibold'),('H3','font-rc-h3 font-semibold'),('H4','font-rc-h4 font-semibold'),('P','font-rc-body'),('Lead','font-rc-h4 text-rc-muted-foreground'),('Large','font-rc-title font-semibold'),('Small','font-rc-small font-medium'),('Muted','font-rc-small text-rc-muted-foreground'),('Blockquote','font-rc-body ps-4 border border-rc-border'),('InlineCode','font-rc-code bg-rc-muted rounded-rc-sm px-1')]:component('typography','RcTypography'+suffix,"text=''",node('Text',{'bind-text':'props.text','class':cls}|({'semantics':'heading'} if suffix in ['H1','H2','H3','H4'] else {})))
part('typography','RcTypographyList','ps-6 gap-2');component('typography','RcTypographyCode',"text=''",node('RichText',{'bind-runs':"[{text:props.text, code:true}]",'class':'bg-rc-muted rounded-rc-md p-4 font-rc-code','on-link':'emit link with event'}))
part('form','RcForm','gap-6');button('form','RcFormSubmit');items['form']['dependencies'].append('field')
component('sonner','RcSonner',"value=false, title='', description='', duration=5000",node('RcToast',{'bind-'+k:'props.'+k for k in ['value','title','description','duration']}|{'on-change':'emit change with event'},slot()));items['sonner']['dependencies'].append('toast')

part('attachment','RcAttachmentGroup','gap-2','Row');button('attachment','RcAttachmentAction');button('attachment','RcAttachmentTrigger')
part('avatar','RcAvatarBadge','rounded-full bg-rc-primary p-0.5','Row');button('alert','RcAlertAction');part('alert-dialog','RcAlertDialogMedia','items-center justify-center','Row')
part('bubble','RcBubbleGroup','gap-2');part('bubble','RcBubbleReactions','gap-1 items-center','Row')
part('item','RcItemGroup','gap-2');component('item','RcItemSeparator','',node('Divider',{'class':'bg-rc-border'}))
part('marker','RcMarkerIcon','w-4 h-4','Row')
component('marker','RcMarker',"variant='default'",node('Row',{'bind-class':"'gap-2 items-center font-rc-small text-rc-muted-foreground ' + {default:'',separator:'',border:'border border-rc-border pb-2'}[props.variant]"},node('Divider',{'if':"props.variant == 'separator'",'class':'flex-1 bg-rc-border'}),slot(),node('Divider',{'if':"props.variant == 'separator'",'class':'flex-1 bg-rc-border'})))
component('bubble','RcBubble',"variant='default', align='start'",node('Column',{'bind-class':"'rounded-rc-xl px-3 py-2 gap-1 font-rc-small ' + {default:'bg-rc-primary text-rc-primary-foreground',secondary:'bg-rc-secondary text-rc-secondary-foreground',muted:'bg-rc-muted text-rc-muted-foreground',tinted:'bg-rc-accent text-rc-accent-foreground',outline:'border border-rc-border',ghost:'',destructive:'bg-rc-destructive-surface text-rc-destructive'}[props.variant] + ' ' + {'start':'self-start','end':'self-end'}[props.align]"},slot()))
part('message','RcMessageGroup','gap-2');part('message','RcMessageAvatar','w-8 h-8','Row')
component('message','RcMessage',"align='start'",node('Row',{'bind-class':"'gap-2 font-rc-small ' + {'start':'flex-row','end':'flex-row-reverse'}[props.align]"},slot()))
component('direction','RcDirectionProvider',"value='ltr'",node('RcDirection',{'bind-value':'props.value'},slot()))
part('drawer','RcDrawerSwipeHandle','items-center justify-center py-2','Row')
for n in ['RcComboboxInput','RcComboboxChipsInput','RcCommandInput','RcQuestionnaireInput','RcSidebarInput']:
    item={'RcCommandInput':'command','RcQuestionnaireInput':'questionnaire','RcSidebarInput':'sidebar'}.get(n,'combobox')
    component(item,n,"value='', label='', placeholder='', enabled=true",node('RcInput',{'bind-'+k:'props.'+k for k in ['value','label','placeholder','enabled']}|{'on-change':'emit change with event','on-submit':'emit submit with event'}));items[item]['dependencies'].append('input')
for n in ['RcComboboxChips','RcComboboxChip','RcComboboxCollection']:part('combobox',n,'gap-1 items-center','Row')
labelpart('combobox','RcComboboxValue');labelpart('select','RcSelectValue')
popup('command','RcCommandDialog')
for item,name in [('dropdown-menu','RcDropdownMenu'),('context-menu','RcContextMenu')]:
    component(item,name+'CheckboxItem',"value=false, label='', enabled=true",node('RcCheckbox',{'bind-'+k:'props.'+k for k in ['value','label','enabled']}|{'on-change':'emit change with event'}));items[item]['dependencies'].append('checkbox')
    component(item,name+'RadioGroup',"value=null, label=''",node('RcRadioGroup',{'bind-value':'props.value','bind-label':'props.label','orientation':'vertical','on-change':'emit change with event'},slot()));items[item]['dependencies'].append('radio-group')
    component(item,name+'RadioItem',"value, selected=false, label='', enabled=true",node('RcRadioGroupItem',{'bind-'+k:'props.'+k for k in ['value','selected','label','enabled']}|{'on-press':'emit press with event'}),node(name+'RadioItem',{'value':'example'}))
    part(item,name+'SubContent','gap-1')
for n in ['RcNavigationMenuList','RcNavigationMenuPositioner']:part('navigation-menu',n,'items-center gap-1','Row')
button('navigation-menu','RcNavigationMenuLink','link');part('navigation-menu','RcNavigationMenuIndicator','bg-rc-primary h-1','View')
button('select','RcSelectScrollUpButton');button('select','RcSelectScrollDownButton')
labelpart('progress','RcProgressLabel');labelpart('progress','RcProgressValue');part('progress','RcProgressTrack','bg-rc-secondary rounded-full h-2','View');part('progress','RcProgressIndicator','bg-rc-primary rounded-full h-2','View')
for n in ['RcQuestionnaireChoiceDescription','RcQuestionnaireDescription','RcQuestionnaireError','RcQuestionnaireTitle']:
    labelpart('questionnaire',n,'font-rc-small '+('text-rc-destructive' if n.endswith('Error') else 'text-rc-foreground'))
for n in ['RcQuestionnaireItem','RcQuestionnaireChoices']:part('questionnaire',n,'gap-3')
part('questionnaire','RcQuestionnaireActions','gap-2 justify-end','Row')
for n in ['RcQuestionnaireSkip','RcQuestionnaireSubmit']:button('questionnaire',n)
component('questionnaire','RcQuestionnaireChoice',"value=false, label='', enabled=true",node('RcCheckbox',{'bind-'+k:'props.'+k for k in ['value','label','enabled']}|{'on-change':'emit change with event'}));items['questionnaire']['dependencies'].append('checkbox')
component('questionnaire','RcQuestionnaireProgress',"value=0",node('RcProgress',{'bind-value':'props.value'}));items['questionnaire']['dependencies'].append('progress')
component('calendar','RcCalendarDayButton',"value='', label='', selected=false, enabled=true",node('Pressable',{'bind-label':'props.label','bind-selected':'props.selected','bind-enabled':'props.enabled','class':'rc-item h-8 w-8','on-press':'emit selected with {value:props.value}'},node('Text', {'bind-text':'props.label','class':'font-rc-small text-center','maxLines':'1'})))
for n in ['RcSidebarGroupAction','RcSidebarMenuSubButton','RcSidebarRail']:button('sidebar',n)
part('sidebar','RcSidebarMenuSubItem','gap-1');labelpart('sidebar','RcSidebarMenuBadge');component('sidebar','RcSidebarMenuSkeleton','',node('RcSkeleton'));items['sidebar']['dependencies'].append('skeleton')
for n in ['RcMessageScrollerProvider','RcMessageScrollerContent','RcMessageScrollerItem']:part('message-scroller',n,'gap-4')
component('message-scroller','RcMessageScrollerViewport',"label='Messages'",node('Scroll',{'axis':'vertical','bind-label':'props.label','follow':'end','class':'flex-1'},node('Column',{'class':'gap-4'},slot())))
button('message-scroller','RcMessageScrollerButton')
# Coalesce concurrent removals before awaiting the pure reducer; a generation
# check rejects stale results. Caller state still owns the queue.
component('toast','RcToaster',"value=[], paused=false, label='Notifications'",node('Popup',{'state':'{pendingIds:[],revision:0}','mode':'notification','side':'bottom','bind-value':'props.value != []','bind-label':'props.label','bind-dismissible':'false'},node('Column',{'class':'gap-2'},node('For',{'each':'toast','in':'props.value','key':'toast.id'},node('Column',{'show':'toast.active','class':'rc-surface p-4 gap-2'},node('Text',{'bind-text':'toast.title','live':'polite','class':'font-rc-small font-medium'}),text(bind='toast.description',classes='font-rc-small text-rc-muted-foreground'),node('RcButton',{'label':'Dismiss','variant':'ghost','on-press':'set pendingIds to pendingIds + [toast.id]; set revision to revision + 1; let version be revision; call uiToast.remove with {value:props.value,ids:pendingIds} into next; if revision == version then set pendingIds to []; emit change with {value:next} end'}),node('RcNativeTimer',{'bind-value':'toast.active','bind-duration':'toast.duration','bind-paused':'props.paused','on-change':'set pendingIds to pendingIds + [toast.id]; set revision to revision + 1; let version be revision; call uiToast.remove with {value:props.value,ids:pendingIds} into next; if revision == version then set pendingIds to []; emit change with {value:next} end'}))),slot())));items['toast']['dependencies'].append('button')
part('input-otp','RcInputOTPGroup','gap-0 items-center','Row')
wrap('input-otp','RcInputOTPSlot','View','w-8 h-8 border border-rc-input rounded-rc-md bg-rc-background',attrs={'part':'otp-slot'})
component('input-otp','RcInputOTPSeparator','',icon('minus'))
# Materialize individual Lucide definitions required by XML, not a native icon bundle.
lucide=json.loads((ROOT/'registry/lucide.json').read_text()); icons={}
for item,info in list(items.items()):
    needed=set()
    for f in info['files']:
        if f.endswith('.xml'):
            for e in E.parse(ROOT/f).iter():
                if e.tag.startswith('RcIcon'):needed.add(e.tag)
    for name in needed:
        match=next((k for k in lucide['icons'] if 'RcIcon'+''.join(p.title() for p in k.split('-'))==name),None)
        assert match, name
        path=f'xml/icons/{name}.xml';info['files'].append(path);info['files'].append('licenses/LUCIDE.txt')
        if name not in icons:
            layers=lucide['icons'][match]['layers']; parent=node('Overlay',{'class':'w-6 h-6'}) if len(layers)>1 else None
            roots=[]
            for layer in layers: roots.append(node('Icon',{'bind-paths':json.dumps(layer['paths'],separators=(',',':')),'bind-label':'props.label','bind-strokeWidth':'props.strokeWidth','fill':layer['fill'],'stroke':'currentColor','class':'w-6 h-6'}))
            if parent is not None:
                for r in roots:parent.append(r)
            else:parent=roots[0]
            write_xml(ROOT/path,node('Component',{'name':name,'props':'label=null, strokeWidth=2'},parent));icons[name]=path
    info['files']=sorted(set(info['files']));info['dependencies']=sorted(set(info['dependencies']))
builtins=['View','Row','Column','Overlay','Pressable','Scroll','List','Text','Button','TextField','TextArea','Toggle','Progress','Divider','Image','Icon','Theme','Direction','Grid','Popup','Checkable','SelectionGroup','Range','Meter','Gesture','Split','Scrollbar','RichText']
files=sorted({f for i in items.values() for f in i['files']})
index={'schema':1,'version':'0.2.0','reference':{'shadcnCommit':'0132174664c07d41262fb51012d0cc782e458e6c','preset':'base-nova','baseColor':'neutral','lucideCommit':lucide['sourceCommit']},'builtins':builtins,'nativeComponents':['RcNativeOTP','RcNativeTimer'],'items':dict(sorted(items.items())),'hashes':{f:hashlib.sha256((ROOT/f).read_bytes()).hexdigest() for f in files},'lucideHash':hashlib.sha256((ROOT/'registry/lucide.json').read_bytes()).hexdigest()}
(ROOT/'registry/index.json').write_text(json.dumps(index,indent=2)+'\n')
# A test invocation per export, including required prop fixtures.
import datetime
start = datetime.date(2026, 9, 27)
page = {'month':'2026-10','title':'October 2026','previousMonth':'2026-09','nextMonth':'2026-11','canPrevious':True,'canNext':True,
        'weekdays':[{'id':str(i),'label':label} for i,label in enumerate(['Sun','Mon','Tue','Wed','Thu','Fri','Sat'])],
        'days':[{'id':(start+datetime.timedelta(days=i)).isoformat(),'date':(start+datetime.timedelta(days=i)).isoformat(),
                 'text':str((start+datetime.timedelta(days=i)).day),'label':(start+datetime.timedelta(days=i)).strftime('%A, %B %d, %Y'),
                 'outside':(start+datetime.timedelta(days=i)).month!=10,'disabled':False,'today':False} for i in range(42)]}
for name in ['RcCalendar','RcDatePicker']:
    samples[name] = node(name, {'bind-page':json.dumps(page,separators=(',',':'))})
# All definitions are independently validated.
write_xml(ROOT/'examples/catalog-smoke.xml',node('RcTheme',{},node('Column',{'class':'gap-4'},*[samples[entry['exports'][0]] for name,entry in items.items() if name != 'theme'])))
(ROOT/'examples/exports.json').write_text(json.dumps([E.tostring(value,encoding='unicode') for value in samples.values()],indent=2)+'\n')
print(f'{len(items)-3} catalog entries + theme/form/sonner; {len(samples)} public exports; {len(icons)} required icons')
