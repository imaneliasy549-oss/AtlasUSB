import importlib.machinery, importlib.util, pathlib, tempfile, unittest, xml.etree.ElementTree as ET
from types import SimpleNamespace
from unittest.mock import patch
P=pathlib.Path(__file__).resolve().parents[1]/'atlasusb'
loader=importlib.machinery.SourceFileLoader('atlasusb',str(P)); spec=importlib.util.spec_from_loader(loader.name,loader); a=importlib.util.module_from_spec(spec); loader.exec_module(a)

class AtlasTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(); self.addCleanup(self.tmp.cleanup)
        self.src=pathlib.Path(self.tmp.name)/'iso'; self.dst=pathlib.Path(self.tmp.name)/'usb'; self.src.mkdir(); self.dst.mkdir()
        for n in ['efi/boot/bootx64.efi','sources/boot.wim','sources/install.wim','setup.exe']:
            p=self.src/n; p.parent.mkdir(parents=True,exist_ok=True); p.write_bytes(n.encode())
    def args(self,**kwargs):
        return SimpleNamespace(**({'bypass':False,'offline':False,'timezone':None,'allow_existing_answer':False,'replace_answer':False}|kwargs))
    def test_analysis(self):
        files,install,split,answers=a.analyze(self.src); self.assertEqual(len(files),4); self.assertIsNone(split); self.assertEqual(install,'sources/install.wim'); self.assertFalse(answers)
    def test_wim_split_plan(self):
        with (self.src/'sources/install.wim').open('wb') as f: f.truncate(a.LIMIT+1)
        self.assertEqual(a.analyze(self.src)[2],'sources/install.wim')
    def test_oversize_other(self):
        with (self.src/'setup.exe').open('wb') as f: f.truncate(a.LIMIT+1)
        with self.assertRaises(a.Error): a.analyze(self.src)
    def test_unsupported_iso(self):
        (self.src/'efi/boot/bootx64.efi').unlink()
        with self.assertRaises(a.Error): a.analyze(self.src)
    def test_case_collision(self):
        (self.src/'SETUP.EXE').touch()
        with self.assertRaises(a.Error): a.analyze(self.src)
    def test_symlink(self):
        (self.src/'link').symlink_to('/etc/passwd')
        with self.assertRaises(a.Error): a.analyze(self.src)
    def test_unsafe_names(self):
        for name in ('../bad','/etc/passwd','bad\\name','foo/CON.txt','foo.','a//b'):
            with self.subTest(name=name),self.assertRaises(a.Error): a.valid_rel(name)
    def test_answer_policy(self):
        with self.assertRaises(a.Error): a.options_policy(self.args(),['autounattend.xml'])
        self.assertFalse(a.options_policy(self.args(allow_existing_answer=True),['autounattend.xml']))
        self.assertTrue(a.options_policy(self.args(bypass=True,replace_answer=True),['autounattend.xml']))
        with self.assertRaises(a.Error): a.options_policy(self.args(bypass=True,replace_answer=True),['sources/unattend.xml'])
    def test_xml(self):
        data=a.answer_xml(True,True,'Iran Standard Time'); doc=ET.fromstring(data)
        tags=doc.findall('.//{'+a.NS+'}Path'); self.assertEqual(len(tags),5); self.assertIn('BypassTPMCheck',tags[0].text); self.assertIn(b'Iran Standard Time',data); self.assertNotIn(b'DiskConfiguration',data); self.assertNotIn(b'Password',data)
    def test_copy_verify_tamper(self):
        files,_,split,_=a.analyze(self.src); d={'files':a.copy_payload(self.src,self.dst,files,split,True,self.args(bypass=True))}
        a.verify_payload(self.dst,d); (self.dst/'setup.exe').write_bytes(b'bad')
        with self.assertRaises(a.Error): a.verify_payload(self.dst,d)
    def test_extra_file_detected(self):
        files,_,split,_=a.analyze(self.src); d={'files':a.copy_payload(self.src,self.dst,files,split,False,self.args())}; (self.dst/'extra').touch()
        with self.assertRaises(a.Error): a.verify_payload(self.dst,d)
    def test_internal_disk_refused(self):
        with self.assertRaises(a.Error): a.check_tree({'type':'disk','tran':'sata','ro':False,'size':10**11})
    def test_readonly_disk_refused(self):
        with self.assertRaises(a.Error): a.check_tree({'type':'disk','tran':'usb','ro':True,'size':10**11})
    def test_mounted_child_refused(self):
        n={'name':'/dev/sdz','type':'disk','tran':'usb','ro':False,'size':10**11,'maj:min':'999:1','children':[{'name':'/dev/sdz1','type':'part','maj:min':'999:2','mountpoints':['/mnt/test']}]}
        with self.assertRaises(a.Error): a.check_tree(n)
    def test_good_usb_mock(self):
        a.check_tree({'name':'/dev/sdz','type':'disk','tran':'usb','ro':False,'size':10**11,'maj:min':'999:1','mountpoints':[None]})
    def test_hash(self):
        p=self.src/'setup.exe'; self.assertEqual(a.check_hash(p,a.sha(p)),a.sha(p))
        with self.assertRaises(a.Error): a.check_hash(p,'0'*64)
    def test_cleanup_no_recursive(self):
        with a.workspace() as p:
            marker=p/'keep'; marker.write_text('safe')
        self.assertTrue(marker.exists()); marker.unlink(); p.rmdir()

    def test_all_groups(self):
        self.assertEqual(len(a.selected_apps(self.args(debloat=['all']))),17)
    def test_balanced(self):
        self.assertEqual(set(a.selected_apps(self.args(debloat=['balanced']))),set(a.APP_GROUPS)-{'xbox','onedrive','teams','outlook'})
    def test_select_and_keep(self):
        self.assertEqual(a.selected_apps(self.args(debloat=['xbox,copilot','news'],keep_app=['xbox'])),('copilot','news'))
    def test_invalid_group(self):
        with self.assertRaises(a.Error): a.selected_apps(self.args(debloat=['defender']))
    def test_individual_check(self):
        args=self.args(bypass_check=['cpu','tpm']); self.assertEqual(a.selected_checks(args),('tpm','cpu'))
        xml=a.answer_xml(False,False,None,checks=a.selected_checks(args)); self.assertIn(b'BypassCPUCheck',xml); self.assertNotIn(b'BypassRAMCheck',xml)
    def test_offline_xml(self):
        xml=a.answer_xml(False,True,None); self.assertIn(b'BypassNRO',xml); self.assertIn(b'HideOnlineAccountScreens',xml); self.assertNotIn(b'Password',xml)
    def test_debloat_xml(self):
        xml=a.answer_xml(True,True,'UTC',('news',)); doc=ET.fromstring(xml)
        passes=[n.attrib['pass'] for n in doc]; self.assertEqual(passes,['windowsPE','specialize','oobeSystem'])
        self.assertIn(b'Debloat.ps1',xml); self.assertIn(b'-Phase Machine',xml); self.assertIn(b'-Phase User',xml)
        self.assertEqual(len(doc.findall('.//{'+a.NS+'}FirstLogonCommands')),1)
        self.assertNotIn(b'DiskConfiguration',xml)
    def test_powershell_allowlist(self):
        script=a.debloat_script(('news',)).decode(); self.assertIn("@('Microsoft.BingNews')",script); self.assertIn('$removeOneDrive = $false',script)
        self.assertIn('Remove-AppxProvisionedPackage',script); self.assertIn('Remove-AppxPackage',script); self.assertNotIn('Microsoft.WindowsStore',script)
        self.assertNotIn('Remove-Item',script); self.assertNotIn('Stop-Service',script)
    def test_onedrive_selection(self):
        script=a.debloat_script(('onedrive',)).decode(); self.assertIn('$removeOneDrive = $true',script); self.assertIn('Get-AuthenticodeSignature',script); self.assertIn('/uninstall',script)
    def test_debloat_payload_and_hash(self):
        files,_,split,_=a.analyze(self.src); args=self.args(debloat=['all'],keep_app=['xbox'])
        d={'files':a.copy_payload(self.src,self.dst,files,split,True,args)}
        self.assertIn(a.DEBLOAT_PATH,d['files']); self.assertIn('autounattend.xml',d['files']); a.verify_payload(self.dst,d)
        (self.dst/a.DEBLOAT_PATH).write_text('tamper')
        with self.assertRaises(a.Error): a.verify_payload(self.dst,d)
    def test_no_debloat_by_default(self):
        files,_,split,_=a.analyze(self.src); d=a.copy_payload(self.src,self.dst,files,split,True,self.args(bypass=True))
        self.assertNotIn(a.DEBLOAT_PATH,d); self.assertNotIn(b'Debloat.ps1',(self.dst/'autounattend.xml').read_bytes())
    def test_debloat_answer_conflict(self):
        with self.assertRaises(a.Error): a.options_policy(self.args(debloat=['news']),['autounattend.xml'])
        self.assertTrue(a.options_policy(self.args(debloat=['news'],replace_answer=True),['autounattend.xml']))
    def test_debloat_path_conflict(self):
        with self.assertRaises(a.Error): a.check_custom_paths({a.DEBLOAT_PATH.upper():4},('news',))
        (self.src/a.DEBLOAT_PATH).mkdir(parents=True)
        with self.assertRaises(a.Error): a.check_custom_paths({},('news',),self.src)
    def test_cli_selection(self):
        args=a.parser().parse_args(['preview','--bypass-check','tpm','--offline','--debloat','all','--keep-app','xbox'])
        self.assertEqual(a.selected_checks(args),('tpm',)); self.assertNotIn('xbox',a.selected_apps(args)); self.assertTrue(args.offline)

    def test_partition_type_constants(self):
        self.assertEqual(a.BASIC_DATA,'ebd0a0a2-b9e5-4433-87c0-68b6b72699c7')
        self.assertEqual(a.ESP,'c12a7328-f81f-11d2-ba4b-00a0c93ec93b')

    def test_set_partition_type_basic_data(self):
        with patch.object(a,'run') as r:
            a.set_partition_type('/dev/sdz',1,'basic-data')
        r.assert_called_once_with('parted','-s','/dev/sdz','set','1','msftdata','on')

    def test_set_partition_type_esp(self):
        with patch.object(a,'run') as r:
            a.set_partition_type('/dev/sdz',1,'esp')
        r.assert_called_once_with('parted','-s','/dev/sdz','set','1','esp','on')

    def test_set_partition_type_rejects_unknown(self):
        with self.assertRaises(a.Error): a.set_partition_type('/dev/sdz',1,'linux')

    def test_collect_driver_files(self):
        root=pathlib.Path(self.tmp.name)/'drivers'; (root/'storage').mkdir(parents=True)
        (root/'storage'/'disk.inf').write_text('[Version]')
        (root/'storage'/'disk.sys').write_bytes(b'driver')
        result=a.collect_driver_files(root)
        self.assertEqual(set(result),{'$WinPEDriver$/storage/disk.inf','$WinPEDriver$/storage/disk.sys'})

    def test_collect_driver_files_requires_inf(self):
        root=pathlib.Path(self.tmp.name)/'drivers'; root.mkdir()
        (root/'readme.txt').write_text('no driver')
        with self.assertRaises(a.Error): a.collect_driver_files(root)

    def test_copy_verify_driver_payload(self):
        files,_,split,_=a.analyze(self.src)
        root=pathlib.Path(self.tmp.name)/'drivers'; root.mkdir()
        (root/'storage.inf').write_text('[Version]')
        drivers=a.collect_driver_files(root)
        data={'files':a.copy_payload(self.src,self.dst,files,split,False,self.args(),drivers)}
        self.assertIn('$WinPEDriver$/storage.inf',data['files'])
        a.verify_payload(self.dst,data)

    def test_new_cli_options(self):
        args=a.parser().parse_args(['write','/tmp/w.iso','--device','/dev/sdz','--partition-type','basic-data','--label','WIN11USB','--split-size','3500','--drivers','/tmp/drivers'])
        self.assertEqual(args.partition_type,'basic-data')
        self.assertEqual(args.label,'WIN11USB')
        self.assertEqual(args.split_size,3500)
        self.assertEqual(args.drivers,'/tmp/drivers')

    def test_repair_type_cli(self):
        args=a.parser().parse_args(['repair-type','--device','/dev/sdz'])
        self.assertEqual(args.device,'/dev/sdz')
        self.assertEqual(args.to,'basic-data')
        esp=a.parser().parse_args(['repair-type','--device','/dev/sdz','--to','esp'])
        self.assertEqual(esp.to,'esp')

    def test_diagnose_cli(self):
        args=a.parser().parse_args(['diagnose','--device','/dev/sdz'])
        self.assertEqual(args.command,'diagnose')

    def test_inspect_list_images_cli(self):
        args=a.parser().parse_args(['inspect','/tmp/w.iso','--list-images'])
        self.assertTrue(args.list_images)

    def test_menu_skips_internal(self):
        with patch.object(a,'disks',return_value=[dict(type='disk',tran='ata')]), \
             patch.object(a,'choose',return_value=None) as menu:
            self.assertIsNone(a.pick_usb())
            self.assertEqual(menu.call_args.args[1],['Refresh','Back'])

    def test_usb_identity_bound_to_selection(self):
        disk=dict(type='disk',tran='usb',size=10**10,name='/dev/sdz')
        with patch.object(a,'disks',return_value=[disk]), patch.object(a,'choose',return_value=0), \
             patch.object(a,'disk_identity',return_value=('old',)), patch.object(a,'target') as target:
            self.assertEqual(a.pick_usb(),('/dev/sdz',('old',)))
            target.assert_called_once_with('/dev/sdz',('old',))

    def test_no_write_on_cancel(self):
        from contextlib import nullcontext
        args=a.parser().parse_args(['write','sample.iso','--device','/dev/sdz'])
        args.snapshot=('original',)
        disk=dict(name=args.device,model='test',size=16*10**9,serial='xyz')
        with patch.object(a,'root'), patch.object(a,'deps'), \
             patch.object(a,'iso_mount',return_value=nullcontext(pathlib.Path('sample.iso'))), \
             patch.object(a,'analyze',return_value=a.analyze(self.src)), \
             patch.object(a,'target',return_value=disk), patch.object(a,'disk_identity',return_value=args.snapshot), \
             patch.object(a,'print_plan'), patch.object(a,'check_hash'), patch.object(a.sys.stdin,'isatty',return_value=True), \
             patch.object(a,'prepare') as prepare, patch.object(a,'choose',return_value=0) as menu:
            with self.assertRaisesRegex(a.Error,'Cancelled'):
                a.main_media(args)
            self.assertEqual(menu.call_args.args[1][0],'Cancel')
            prepare.assert_not_called()

    def test_preview_runs_without_write(self):
        with patch.object(a.sys.stdin,'isatty',return_value=True), patch.object(a.sys.stdout,'isatty',return_value=True), \
             patch.object(a,'choose',side_effect=[0,0,None]), patch.object(a,'root'), patch.object(a,'deps'), \
             patch.object(a,'pick_usb',return_value=('/dev/sdz',('snapshot',))), \
             patch.object(a,'pick_iso',return_value='/tmp/Windows 11.iso'), patch('builtins.input',return_value=''), \
             patch.object(a,'main_media') as media:
            self.assertEqual(a.wizard(),0)
            args=media.call_args.args[0]
            self.assertEqual((args.command,args.iso,args.snapshot),('plan','/tmp/Windows 11.iso',('snapshot',)))

    def test_usb_status(self):
        disk = dict(size=16*10**9)
        self.assertEqual(a.usb_status(disk), 'USB')
        self.assertEqual(a.usb_status(dict(disk,ro=True)), 'read only')
        self.assertEqual(a.usb_status(dict(size=1024)), 'too small')
        self.assertEqual(a.usb_status(dict(disk,children=[dict(mountpoints=['/mnt'])])), 'mounted')

    def test_source_change(self):
        iso=self.src/'sample.iso'
        iso.write_bytes(b'old')
        before=a.file_identity(iso)
        iso.write_bytes(b'new iso')
        self.assertNotEqual(before,a.file_identity(iso))

    def test_duplicate_manifest_name(self):
        with self.assertRaisesRegex(a.Error,'Duplicate manifest'):
            a.verify_payload(self.dst,{'files':{'Setup.exe':{},'setup.exe':{}}})

    def test_refresh_usb(self):
        with patch.object(a,'disks',return_value=[]) as scan, patch.object(a,'choose',side_effect=[0,1]):
            self.assertIsNone(a.pick_usb())
            self.assertEqual(scan.call_count,2)

if __name__=='__main__': unittest.main()
