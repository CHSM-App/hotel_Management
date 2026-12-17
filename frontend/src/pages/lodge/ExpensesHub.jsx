import { useState } from 'react';
import MotionButton from '../../components/MotionButton';
import SectionTabs from './SectionTabs';
import ExpensesPanel from './ExpensesPanel';
import LedgerPage from './accounts/LedgerPage';
import './FinanceTabs.css';

const TABS = [
  { id: 'expenses', name: 'Expenses' },
  { id: 'recurring', name: 'Recurring' },
  { id: 'vendors', name: 'Vendors' },
  { id: 'categories', name: 'Categories' },
];

// One Expenses page: the day-wise expense book, plus recurring bills, vendors
// and categories behind the same top tab bar.
export default function ExpensesHub({ onViewReport, ...ledgerProps }) {
  const [tab, setTab] = useState('expenses');
  return (
    <div>
      <div className="finance-tabs-row">
        <div className="finance-tabs">
          <SectionTabs ariaLabel="Expenses sections" activeId={tab} onChange={setTab} tabs={TABS} />
        </div>
        <MotionButton type="button" className="btn-secondary" onClick={onViewReport}>
          View Report
        </MotionButton>
      </div>
      {tab === 'expenses' ? (
        <LedgerPage kind="expenses" title="Expenses" hint="What you spent" {...ledgerProps} />
      ) : (
        <ExpensesPanel fixedTab={tab} />
      )}
    </div>
  );
}
