import "./my-attendance-mobile.css";
import GridTable from "@/shared/data-grid/GridTable";
import { useMutation, useQueryClient } from "@tanstack/react-query";
import { useAuthStore } from "@/store/authStore";
import { useMobile } from "@/components/mobile/useMobile";
import { MobileDisclosure, MobileFilters } from "@/components/mobile/MobilePrimitives";
import { Button } from "@/components/ui/button";
import { recordPreviewProps } from "@/components/RecordQuickPreview";
import { useMemo, useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { CalendarDays, Clock } from "lucide-react";
import { Badge } from "@/components/ui/badge";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { attendanceApi } from "@/services/api";
import { formatDateTime, statusColor } from "@/lib/utils";
import { usePageTitle } from "@/hooks/use-page-title";

type AttendanceRow = {
  id?: number;
  date?: string;
  attendance_date?: string;
  status?: string;
  hours_worked?: number | string;
  total_hours?: number | string;
  overtime_hours?: number | string;
  check_in?: string;
  check_out?: string;
  remarks?: string;
};

function isoDate(date: Date) {
  return `${date.getFullYear()}-${String(date.getMonth()+1).padStart(2,"0")}-${String(date.getDate()).padStart(2,"0")}`;
}

export default function MyAttendancePage() {
  usePageTitle("My Attendance");
  const phone=useMobile(480);
  const mobile = useMobile(), user = useAuthStore(state => state.user), cache = useQueryClient();
  const punch = useMutation({ mutationFn: (direction: "in" | "out") => direction === "in" ? attendanceApi.checkIn({source:"Web"}) : attendanceApi.checkOut({}), onSuccess: () => { for (const key of ["my-attendance-today", "my-attendance", "my-attendance-summary", "attendance-today"]) void cache.invalidateQueries({queryKey:[key]}); } });
  const today = new Date();
  const firstDay = new Date(today.getFullYear(), today.getMonth(), 1);
  const [fromDate, setFromDate] = useState(isoDate(firstDay));
  const [toDate, setToDate] = useState(isoDate(today));

  const month = useMemo(() => Number(fromDate.slice(5, 7)) || today.getMonth() + 1, [fromDate, today]);
  const year = useMemo(() => Number(fromDate.slice(0, 4)) || today.getFullYear(), [fromDate, today]);

  const todayQuery = useQuery({
    queryKey: ["my-attendance-today"],
    queryFn: () => attendanceApi.getToday().then((r) => r.data as AttendanceRow | null),
    retry: false,
  });

  const attendance = useQuery({
    queryKey: ["my-attendance", fromDate, toDate],
    queryFn: () => attendanceApi.myAttendance(fromDate, toDate).then((r) => r.data as AttendanceRow[]),
    retry: false,
  });

  const summary = useQuery({
    queryKey: ["my-attendance-summary", month, year],
    queryFn: () => attendanceApi.monthlySummary(month, year).then((r) => r.data as Record<string, number>),
    retry: false,
  });

  const rows = Array.isArray(attendance.data) ? attendance.data : [];
  const todayRecord = todayQuery.data;

  return (
    <div className="hrms-my-attendance-page space-y-6">
      <div>
        <h1 className="page-title">My Attendance</h1>
        <p className="text-sm text-muted-foreground">View your attendance, hours, and overtime without register or lock controls.</p>
      </div>

      {mobile && <section className="rounded-2xl border bg-card p-4 space-y-3" aria-label="Attendance home"><h2 className="font-semibold">Today · {isoDate(today)}</h2>{todayQuery.isPending ? <p role="status">Checking attendance…</p> : todayQuery.isError ? <p role="alert">Attendance unavailable. <Button type="submit" variant="outline" onClick={() => todayQuery.refetch()}>Retry</Button></p> : <><p>{todayRecord?.check_out ? "Checked out" : todayRecord?.check_in ? "Checked in" : "Not checked in"} · {todayRecord?.hours_worked ?? todayRecord?.total_hours ?? 0} hours</p><p className="text-sm text-muted-foreground">Last punch: {todayRecord?.check_out || todayRecord?.check_in ? formatDateTime((todayRecord?.check_out || todayRecord?.check_in)!) : "No punch today"}</p>{!!user?.employee_id && !todayRecord?.check_out && <Button className="w-full" disabled={punch.isPending} onClick={() => punch.mutate(todayRecord?.check_in ? "out" : "in")}>{punch.isPending ? "Saving…" : todayRecord?.check_in ? "Check Out" : "Check In"}</Button>}</>}{punch.isError && <p role="alert" className="text-destructive text-sm">{(punch.error as {response?:{data?:{detail?:string}}})?.response?.data?.detail || "Unable to save attendance. Try again."}</p>}</section>}
      <div className="hrms-my-attendance-kpis grid gap-4 md:grid-cols-4">
        {[
          ["Present", summary.data?.present_days],
          ["Absent", summary.data?.absent_days],
          ["Half Day", summary.data?.half_days],
          ["Overtime", summary.data?.overtime_hours],
        ].map(([label, value]) => (
          <Card key={label}>
            <CardContent className="p-4">
              <p className="text-xs uppercase text-muted-foreground">{label}</p>
              <p className="mt-1 text-2xl font-semibold">{value ?? (phone?"—":0)}</p>
            </CardContent>
          </Card>
        ))}
      </div>

      {phone&&summary.isError&&<p role="alert" className="text-sm text-destructive">Monthly summary unavailable. <Button variant="outline" disabled={summary.isFetching} onClick={()=>summary.refetch()}>Retry summary</Button></p>}
      <MobileDisclosure title="Today details" maxWidth={480}><Card>
        <CardHeader>
          <CardTitle className="flex items-center gap-2 text-base">
            <Clock className="h-4 w-4" />
            Today
          </CardTitle>
        </CardHeader>
        <CardContent className="grid gap-3 text-sm md:grid-cols-4">
          <div>
            <p className="text-muted-foreground">Status</p>
            <Badge className={statusColor(todayRecord?.status || (phone&&(todayQuery.isPending||todayQuery.isError)?"Unavailable":"Not Marked"))}>{todayRecord?.status || (phone&&(todayQuery.isPending||todayQuery.isError)?"Unavailable":"Not Marked")}</Badge>
          </div>
          <div>
            <p className="text-muted-foreground">Check In</p>
            <p>{todayRecord?.check_in ? formatDateTime(todayRecord.check_in) : "-"}</p>
          </div>
          <div>
            <p className="text-muted-foreground">Check Out</p>
            <p>{todayRecord?.check_out ? formatDateTime(todayRecord.check_out) : "-"}</p>
          </div>
          <div>
            <p className="text-muted-foreground">Hours</p>
            <p>{todayRecord?.hours_worked ?? todayRecord?.total_hours ?? "-"}</p>
          </div>
        </CardContent>
      </Card></MobileDisclosure>

      <Card>
        <CardHeader className="gap-4 md:flex-row md:items-center md:justify-between">
          <CardTitle className="flex items-center gap-2 text-base">
            <CalendarDays className="h-4 w-4" />
            Attendance History
          </CardTitle>
          <MobileFilters chips={[fromDate,toDate]} label="Attendance period"><div className="grid gap-2 sm:grid-cols-2">
            <Input aria-label="Attendance from date" type="date" value={fromDate} onChange={(event) => setFromDate(event.target.value)} />
            <Input aria-label="Attendance to date" type="date" value={toDate} onChange={(event) => setToDate(event.target.value)} />
          </div></MobileFilters>
        </CardHeader>
        <CardContent>
          {phone&&attendance.isError&&<p role="alert" className="mb-3 text-sm text-destructive">Attendance history unavailable. <Button variant="outline" disabled={attendance.isFetching} onClick={()=>attendance.refetch()}>Retry history</Button></p>}
          {phone&&attendance.isPending&&<p role="status">Loading attendance history…</p>}
          {phone && attendance.data && (
            <div className="hrms-my-attendance-records">
              {rows.length ? rows.map((row, index) => (
                <article key={row.id || `${row.date}-${index}`} className="grid gap-2 rounded-md border p-3">
                  <header className="flex flex-wrap items-center justify-between gap-2">
                    <strong>{row.attendance_date || row.date || "–"}</strong>
                    <Badge className={statusColor(row.status || "Not Marked")}>{row.status || "Not Marked"}</Badge>
                  </header>
                  <dl className="grid grid-cols-2 gap-2 text-sm">
                    <div><dt>Hours worked</dt><dd>{row.hours_worked ?? row.total_hours ?? "–"}</dd></div>
                    <div><dt>Overtime hours</dt><dd>{row.overtime_hours ?? 0}</dd></div>
                    {row.remarks && <div className="col-span-2"><dt>Remarks</dt><dd>{row.remarks}</dd></div>}
                  </dl>
                </article>
              )) : <p className="text-sm text-muted-foreground">No attendance found for this period.</p>}
            </div>
          )}
          {!phone && <div className="overflow-x-auto">
            <GridTable gridId="apps/hrms/pages/attendance/MyAttendancePage:table-1" className="min-w-full text-sm">
              <thead>
                <tr className="border-b text-left text-muted-foreground">
                  <th className="py-2 pr-4 font-medium">Date</th>
                  <th className="py-2 pr-4 font-medium">Status</th>
                  <th className="py-2 pr-4 font-medium">Hours</th>
                  <th className="py-2 pr-4 font-medium">OT Hours</th>
                  <th className="py-2 pr-4 font-medium">Remarks</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((row, index) => (
                  <tr {...recordPreviewProps(row)} key={row.id || `${row.date}-${index}`} className="border-b last:border-0">
                    <td className="py-3 pr-4">{row.attendance_date || row.date || "-"}</td>
                    <td className="py-3 pr-4"><Badge className={statusColor(row.status || "Not Marked")}>{row.status || "Not Marked"}</Badge></td>
                    <td className="py-3 pr-4">{row.hours_worked ?? row.total_hours ?? "-"}</td>
                    <td className="py-3 pr-4">{row.overtime_hours ?? 0}</td>
                    <td className="py-3 pr-4">{row.remarks || "-"}</td>
                  </tr>
                ))}
                {!rows.length && (
                  <tr>
                    <td colSpan={5} className="py-8 text-center text-muted-foreground">
                      {attendance.isLoading ? "Loading attendance..." : "No attendance found for this period."}
                    </td>
                  </tr>
                )}
              </tbody>
            </GridTable>
          </div>}
        </CardContent>
      </Card>
    </div>
  );
}
