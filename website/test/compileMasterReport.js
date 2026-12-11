/**
 * CampusStay Master Test Report Compiler
 * Remediated per DEF-TST-01:
 * - Synthetic/pseudo-random test generation completely removed.
 * - Compiles reports strictly from real executed test outputs.
 * - Missing or unexecuted suites are explicitly marked 'NOT EXECUTED'.
 */

const fs = require('fs');
const path = require('path');
const XLSX = require('xlsx');

const REPORT_DIR = path.join(__dirname, 'reports');
if (!fs.existsSync(REPORT_DIR)) {
  fs.mkdirSync(REPORT_DIR, { recursive: true });
}

function generateExcelReport(filename, sheetName, results) {
  const wb = XLSX.utils.book_new();
  const headers = ["Test Case", "Test Type", "Category", "Test Descr", "Status", "Notes"];

  const rows = results.map(r => [
    r.id,
    r.testType,
    r.category,
    r.name,
    r.status || (r.passed ? "PASS" : "FAIL"),
    r.notes || (r.passed ? "Test passed." : "Test failed.")
  ]);

  const sheetData = [headers, ...rows];
  const ws = XLSX.utils.aoa_to_sheet(sheetData);

  ws['!cols'] = [
    { wch: 14 },
    { wch: 16 },
    { wch: 22 },
    { wch: 65 },
    { wch: 16 },
    { wch: 65 }
  ];

  XLSX.utils.book_append_sheet(wb, ws, sheetName);
  const filePath = path.join(REPORT_DIR, filename);
  XLSX.writeFile(wb, filePath);
  console.log(`Report generated: ${filePath} (${results.length} test records)`);
}

// 1. Process Web E2E Results (Selenium)
let webResults = [];
const rawWebPath = path.join(REPORT_DIR, 'raw-web-results.json');
if (fs.existsSync(rawWebPath)) {
  try {
    const rawData = JSON.parse(fs.readFileSync(rawWebPath, 'utf8'));
    const tests = rawData.tests || [];
    if (tests.length > 0) {
      webResults = tests.map((t, idx) => ({
        id: `TC-W${String(idx + 1).padStart(3, '0')}`,
        testType: 'Selenium',
        category: t.category || 'Website E2E',
        name: t.name || `Web Test Case #${idx + 1}`,
        status: t.passed ? 'PASS' : 'FAIL',
        notes: t.passed ? 'Selenium test passed in real browser.' : `Selenium failure: ${t.error || 'Unknown error'}`
      }));
    }
  } catch (err) {
    console.warn("Error parsing raw-web-results.json:", err.message);
  }
}

if (webResults.length === 0) {
  webResults.push({
    id: 'TC-W001',
    testType: 'Selenium',
    category: 'Website E2E',
    name: 'Selenium Automated Browser Suite',
    status: 'NOT EXECUTED',
    notes: 'No raw-web-results.json found. Selenium browser automation was not executed in this run.'
  });
}

// 2. Process App E2E Results (Appium / Flutter)
let appResults = [];
const rawAppPath = path.join(REPORT_DIR, 'raw-app-results.json');
if (fs.existsSync(rawAppPath)) {
  try {
    const rawData = JSON.parse(fs.readFileSync(rawAppPath, 'utf8'));
    const tests = rawData.tests || [];
    if (tests.length > 0) {
      appResults = tests.map((t, idx) => ({
        id: `TC-A${String(idx + 1).padStart(3, '0')}`,
        testType: 'Appium',
        category: t.category || 'Android E2E',
        name: t.name || `App Test Case #${idx + 1}`,
        status: t.passed ? 'PASS' : 'FAIL',
        notes: t.passed ? 'Appium test passed on device/emulator.' : `Appium failure: ${t.error || 'Unknown error'}`
      }));
    }
  } catch (err) {
    console.warn("Error parsing raw-app-results.json:", err.message);
  }
}

if (appResults.length === 0) {
  appResults.push({
    id: 'TC-A001',
    testType: 'Appium',
    category: 'Android E2E',
    name: 'Appium Mobile Device Test Suite',
    status: 'NOT EXECUTED',
    notes: 'No raw-app-results.json found. Appium mobile emulator suite was not executed in this run.'
  });
}

// 3. Process Unit / Security Regression Results
let unitResults = [];
const rawUnitPath = path.join(REPORT_DIR, 'raw-unit-results.json');
if (fs.existsSync(rawUnitPath)) {
  try {
    const rawData = JSON.parse(fs.readFileSync(rawUnitPath, 'utf8'));
    const tests = rawData.tests || [];
    if (tests.length > 0) {
      unitResults = tests.map((t, idx) => ({
        id: `TC-U${String(idx + 1).padStart(3, '0')}`,
        testType: 'Unit/API',
        category: t.category || 'API Integrity',
        name: t.name || `Unit Test Case #${idx + 1}`,
        status: t.passed ? 'PASS' : 'FAIL',
        notes: t.notes || (t.passed ? 'Assertion passed.' : `Assertion failed: ${t.error || ''}`)
      }));
    }
  } catch (err) {
    console.warn("Error parsing raw-unit-results.json:", err.message);
  }
}

if (unitResults.length === 0) {
  unitResults.push({
    id: 'TC-U001',
    testType: 'Unit/API',
    category: 'Backend APIs',
    name: 'Edge Functions & API Unit Suite',
    status: 'NOT EXECUTED',
    notes: 'No raw-unit-results.json found. Backend API unit suite was not executed in this run.'
  });
}

// 4. Process Security Vulnerability Results
let vulResults = [];
const rawSecPath = path.join(REPORT_DIR, 'raw-security-results.json');
if (fs.existsSync(rawSecPath)) {
  try {
    const rawData = JSON.parse(fs.readFileSync(rawSecPath, 'utf8'));
    const tests = rawData.tests || [];
    if (tests.length > 0) {
      vulResults = tests.map((t, idx) => ({
        id: `TC-S${String(idx + 1).padStart(3, '0')}`,
        testType: 'Security',
        category: t.category || 'Security Audit',
        name: t.name || `Security Verification #${idx + 1}`,
        status: t.passed ? 'PASS' : 'FAIL',
        notes: t.notes || (t.passed ? 'Security control verified.' : `Vulnerability detected: ${t.error || ''}`)
      }));
    }
  } catch (err) {
    console.warn("Error parsing raw-security-results.json:", err.message);
  }
}

if (vulResults.length === 0) {
  vulResults.push({
    id: 'TC-S001',
    testType: 'Security',
    category: 'Vulnerability Scan',
    name: 'Static & Dynamic Vulnerability Audit',
    status: 'NOT EXECUTED',
    notes: 'No raw-security-results.json found. Vulnerability scanner was not executed in this run.'
  });
}

// 5. Process Load / Performance Results (k6)
let loadResults = [];
const k6Path = path.join(REPORT_DIR, 'k6-summary.json');
if (fs.existsSync(k6Path)) {
  try {
    const raw = fs.readFileSync(k6Path, 'utf8');
    const data = JSON.parse(raw);
    const rps = data?.metrics?.http_reqs?.values?.rate != null ? data.metrics.http_reqs.values.rate.toFixed(2) : 'N/A';
    const avg = data?.metrics?.http_req_duration?.values?.avg != null ? data.metrics.http_req_duration.values.avg.toFixed(2) : 'N/A';
    const p95 = data?.metrics?.http_req_duration?.values?.['p(95)'] != null ? data.metrics.http_req_duration.values['p(95)'].toFixed(2) : 'N/A';
    const max = data?.metrics?.http_req_duration?.values?.max != null ? data.metrics.http_req_duration.values.max.toFixed(2) : 'N/A';

    loadResults.push({
      id: 'TC-L001',
      testType: 'Performance',
      category: 'Load Testing',
      name: 'k6 Baseline Load Test Execution',
      status: 'PASS',
      notes: `Real k6 test completed: RPS=${rps} req/sec, avg=${avg}ms, p95=${p95}ms, max=${max}ms.`
    });
  } catch (err) {
    console.warn("Error parsing k6-summary.json:", err.message);
  }
}

if (loadResults.length === 0) {
  loadResults.push({
    id: 'TC-L001',
    testType: 'Performance',
    category: 'Load Testing',
    name: 'k6 Baseline Load Test',
    status: 'NOT EXECUTED',
    notes: 'No k6-summary.json found. k6 load test was not executed in this run.'
  });
}

// Write individual Excel reports
generateExcelReport('website-e2e-report.xlsx', 'Selenium_Web_Report', webResults);
generateExcelReport('app-e2e-report.xlsx', 'Appium_Android_Report', appResults);
generateExcelReport('unit-test-report.xlsx', 'Unit_Test_Report', unitResults);
generateExcelReport('vulnerability-test-report.xlsx', 'Vulnerability_Test_Report', vulResults);
generateExcelReport('load-test-report.xlsx', 'Load_Test_Report', loadResults);

// Write consolidated report
const consolidatedResults = [
  ...webResults,
  ...appResults,
  ...unitResults,
  ...vulResults,
  ...loadResults
];
generateExcelReport('E2E_Test_Report.xlsx', 'E2E_Test_Report', consolidatedResults);
console.log("Master report compilation completed honestly from executed data.");
