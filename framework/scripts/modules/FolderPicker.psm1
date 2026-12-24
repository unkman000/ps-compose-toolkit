# FolderPicker.psm1 - 新式フォルダ選択ダイアログ
# Windows Vista 以降の IFileDialog (FOS_PICKFOLDERS) を使用
# Add-Type で C# コードを動的コンパイル

# 既にロード済みなら再ロードしない
if (-not ('MyApp.Native.FolderPicker' -as [type])) {

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
using System.IO;

namespace MyApp.Native
{
    public static class FolderPicker
    {
        public static string Show(string title, string initialDir, IntPtr hwndOwner)
        {
            IFileOpenDialog dialog = null;
            try
            {
                dialog = (IFileOpenDialog)new FileOpenDialog();

                uint options;
                dialog.GetOptions(out options);
                // FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST
                options |= 0x20 | 0x40 | 0x800;
                dialog.SetOptions(options);

                if (!string.IsNullOrEmpty(title))
                    dialog.SetTitle(title);

                if (!string.IsNullOrEmpty(initialDir) && Directory.Exists(initialDir))
                {
                    IShellItem initItem;
                    Guid riid = typeof(IShellItem).GUID;
                    if (SHCreateItemFromParsingName(initialDir, IntPtr.Zero, ref riid, out initItem) == 0)
                    {
                        try { dialog.SetFolder(initItem); }
                        finally { Marshal.ReleaseComObject(initItem); }
                    }
                }

                uint hr = dialog.Show(hwndOwner);
                if (hr != 0) return null;  // キャンセル等

                IShellItem result = null;
                try
                {
                    dialog.GetResult(out result);
                    IntPtr pszPath;
                    result.GetDisplayName(SIGDN_FILESYSPATH, out pszPath);
                    try
                    {
                        return Marshal.PtrToStringUni(pszPath);
                    }
                    finally
                    {
                        Marshal.FreeCoTaskMem(pszPath);
                    }
                }
                finally
                {
                    if (result != null) Marshal.ReleaseComObject(result);
                }
            }
            finally
            {
                if (dialog != null) Marshal.ReleaseComObject(dialog);
            }
        }

        private const uint SIGDN_FILESYSPATH = 0x80058000;

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern int SHCreateItemFromParsingName(
            string pszPath,
            IntPtr pbc,
            ref Guid riid,
            out IShellItem ppv);
    }

    [ComImport]
    [Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")]
    [ClassInterface(ClassInterfaceType.None)]
    internal class FileOpenDialog { }

    [ComImport]
    [Guid("d57c7288-d4ad-4768-be02-9d969532d960")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog
    {
        // IModalWindow
        [PreserveSig]
        uint Show([In] IntPtr parent);
        // IFileDialog
        void SetFileTypes(); void SetFileTypeIndex(); void GetFileTypeIndex();
        void Advise(); void Unadvise();
        void SetOptions([In] uint fos);
        void GetOptions(out uint fos);
        void SetDefaultFolder([In] IShellItem psi);
        void SetFolder([In] IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([In, MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([In, MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel(); void SetFileNameLabel();
        void GetResult(out IShellItem ppsi);
        void AddPlace(); void SetDefaultExtension();
        void Close(); void SetClientGuid(); void ClearClientData();
        void SetFilter();
        // IFileOpenDialog
        void GetResults();
        void GetSelectedItems();
    }

    [ComImport]
    [Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem
    {
        void BindToHandler();
        void GetParent();
        void GetDisplayName([In] uint sigdnName, out IntPtr ppszName);
        void GetAttributes();
        void Compare();
    }
}
"@ -ReferencedAssemblies System.Runtime.InteropServices

}  # end if (-not ...)

function Show-FolderPickerDialog {
    <#
    .SYNOPSIS
        新式フォルダ選択ダイアログ (Vista スタイル) を表示する
    .PARAMETER Title
        ダイアログのタイトル
    .PARAMETER InitialDirectory
        初期表示するフォルダパス (存在しない場合は無視)
    .PARAMETER OwnerWindow
        親ウィンドウ (System.Windows.Window または HWND IntPtr)
    .OUTPUTS
        選択されたフォルダのフルパス (キャンセル時は $null)
    #>
    param(
        [string]$Title = 'フォルダを選択',
        [string]$InitialDirectory = '',
        $OwnerWindow = $null
    )

    # OwnerWindow から HWND を取得
    $hwnd = [IntPtr]::Zero
    if ($null -ne $OwnerWindow) {
        if ($OwnerWindow -is [IntPtr]) {
            $hwnd = $OwnerWindow
        } elseif ($OwnerWindow -is [System.Windows.Window]) {
            $helper = New-Object System.Windows.Interop.WindowInteropHelper($OwnerWindow)
            $hwnd = $helper.Handle
        }
    }

    return [MyApp.Native.FolderPicker]::Show($Title, $InitialDirectory, $hwnd)
}

Export-ModuleMember -Function Show-FolderPickerDialog
