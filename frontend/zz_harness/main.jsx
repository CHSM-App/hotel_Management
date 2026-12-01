// Temporary test page for a browser check. Safe to delete.
import { createRoot } from 'react-dom/client';
import { BrowserRouter } from 'react-router-dom';
import '../src/index.css';
import { ToastProvider } from '../src/components/Toast';
import ServicesPanel from '../src/pages/lodge/ServicesPanel';

localStorage.setItem('lms.session', JSON.stringify({ token: 'fake', role: 'OWNER', name: 'Tester' }));
createRoot(document.getElementById('root')).render(
  <ToastProvider>
    <BrowserRouter>
      <div style={{ padding: 20 }}>
        <ServicesPanel lodge={{ id: 1, name: 'Test Lodge', hasOtherServices: true }} canBill canReadBills />
      </div>
    </BrowserRouter>
  </ToastProvider>,
);
