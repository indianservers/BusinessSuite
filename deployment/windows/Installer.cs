using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Windows.Forms;

static class Installer {
    [STAThread]
    static void Main(string[] args) {
        try {
            string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "BusinessSuite");
            string destination = Path.Combine(root, "app");
            if (Directory.Exists(destination))
                throw new IOException("BusinessSuite is already installed at " + destination);
            string staging = Path.Combine(root, "setup-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(staging);
            using (var payload = Assembly.GetExecutingAssembly().GetManifestResourceStream("payload.zip"))
            using (var archive = new ZipArchive(payload, ZipArchiveMode.Read))
                archive.ExtractToDirectory(staging);
            Directory.Move(staging, destination);
            string programs = Environment.GetFolderPath(Environment.SpecialFolder.Programs);
            Directory.CreateDirectory(programs);
            File.Copy(Path.Combine(destination, "BusinessSuite.cmd"), Path.Combine(programs, "BusinessSuite.cmd"), true);
            if (Array.IndexOf(args, "--no-launch") < 0)
                Process.Start(Path.Combine(destination, "BusinessSuite.cmd"));
        } catch (Exception error) {
            if (Array.IndexOf(args, "--no-launch") < 0)
                MessageBox.Show(error.Message, "BusinessSuite Setup");
            Environment.ExitCode = 1;
        }
    }
}
