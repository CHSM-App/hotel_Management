import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import Login from './pages/auth/Login';
import OwnerDashboard from './pages/lodge/OwnerDashboard';
import UserGuide from './pages/lodge/UserGuide';
import AdminLogin from './pages/internal/AdminLogin';
import LodgesDashboard from './pages/internal/LodgesDashboard';
import LodgeRegistration from './pages/internal/LodgeRegistration';
import LodgeDetail from './pages/internal/LodgeDetail';
import LodgePublicPage from './pages/public/LodgePublicPage';
import PrivacyPolicy from './pages/public/PrivacyPolicy';
import DeleteAccount from './pages/public/DeleteAccount';
import HelpCenter from './pages/public/HelpCenter';
import OrderPage from './pages/public/OrderPage';
import FeedbackPage from './pages/public/FeedbackPage';
import AssetQrPage from './pages/lodge/AssetQrPage';
import NotFound from './pages/NotFound';
import RequireStaff from './components/RequireStaff';
import RequireLodgeAuth from './components/RequireLodgeAuth';
import RedirectIfAuthed from './components/RedirectIfAuthed';
import { ToastProvider } from './components/Toast';
import GlobalLoader from './components/GlobalLoader';

function App() {
  // ToastProvider sits outside the router, so a toast raised by an action that
  // navigates away survives the navigation and is still read where it lands.
  return (
    <ToastProvider>
      <GlobalLoader />
      <BrowserRouter>
        <Routes>
          <Route path="/" element={<Navigate to="/login" replace />} />

          {/* Public, unauthenticated — a lodge's customer-facing room/rate page. */}
          <Route path="/hotel/:slug" element={<LodgePublicPage />} />

          {/* Public, unauthenticated — privacy policy and account-deletion
              instructions, linked from the login footer. */}
          <Route path="/privacy" element={<PrivacyPolicy />} />
          <Route path="/delete-account" element={<DeleteAccount />} />
          <Route path="/help" element={<HelpCenter />} />

          {/* Public, unauthenticated — what the food QR codes point at. One link
              per property for room service (the guest gives their room number and
              the PIN from check-in), and one per dining table. The table route is
              /order/t/:token rather than nesting under a slug because the token
              already identifies the property, and a shorter URL makes a denser,
              more scannable QR. */}
          <Route path="/order/t/:token" element={<OrderPage mode="table" />} />
          <Route path="/order/:slug" element={<OrderPage mode="lodge" />} />

          {/* Public, unauthenticated — what a scanned asset QR opens: one
              standalone page with just that asset's record, same trust model
              as the table route above (the qr_token in the URL is the whole
              credential). No sidebar, no dashboard, nothing to navigate. */}
          <Route path="/asset/:token" element={<AssetQrPage />} />

          {/* Public, unauthenticated — the post-checkout "how was your stay"
              page, reached by the link in the feedback-request WhatsApp
              message (feedbackRequests.service.js), same trust model as the
              routes above: the token in the URL is the whole credential. */}
          <Route path="/feedback/:token" element={<FeedbackPage />} />

          {/* Lodge owner / reception / kitchen sign-in. Wrapped so Back from the
              dashboard cannot land on a sign-in form the user has already
              satisfied — it bounces straight back to /dashboard. */}
          <Route
            path="/login"
            element={
              <RedirectIfAuthed to="/dashboard">
                <Login />
              </RedirectIfAuthed>
            }
          />
          <Route
            path="/dashboard"
            element={
              <RequireLodgeAuth>
                <OwnerDashboard />
              </RequireLodgeAuth>
            }
          />

          {/* Behind the same gate as the dashboard: the guide names this
              property and is filtered to the reader's own permissions, so it is
              not public help text. */}
          <Route
            path="/guide"
            element={
              <RequireLodgeAuth>
                <UserGuide />
              </RequireLodgeAuth>
            }
          />

          {/* Staff-only, all unlisted below. Not linked from any nav — reached by direct URL. */}
          <Route
            path="/vtadmin"
            element={
              <RedirectIfAuthed to="/vt-internal/dashboard" when="staff">
                <AdminLogin />
              </RedirectIfAuthed>
            }
          />
          <Route
            path="/vt-internal/dashboard"
            element={
              <RequireStaff>
                <LodgesDashboard />
              </RequireStaff>
            }
          />
          <Route
            path="/vt-internal/lodges/new"
            element={
              <RequireStaff>
                <LodgeRegistration />
              </RequireStaff>
            }
          />
          {/* Ranked below /lodges/new by the router regardless of order here —
              a static segment always beats a dynamic one. */}
          <Route
            path="/vt-internal/lodges/:id"
            element={
              <RequireStaff>
                <LodgeDetail />
              </RequireStaff>
            }
          />

          <Route path="*" element={<NotFound />} />
        </Routes>
      </BrowserRouter>
    </ToastProvider>
  );
}

export default App;
