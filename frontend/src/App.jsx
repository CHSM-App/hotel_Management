import { lazy, Suspense } from 'react';
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
const Login = lazy(() => import('./pages/auth/Login'));
const OwnerDashboard = lazy(() => import('./pages/lodge/OwnerDashboard'));
const UserGuide = lazy(() => import('./pages/lodge/UserGuide'));
const AdminLogin = lazy(() => import('./pages/internal/AdminLogin'));
const LodgesDashboard = lazy(() => import('./pages/internal/LodgesDashboard'));
const LodgeRegistration = lazy(() => import('./pages/internal/LodgeRegistration'));
const LodgeDetail = lazy(() => import('./pages/internal/LodgeDetail'));
const LodgePublicPage = lazy(() => import('./pages/public/LodgePublicPage'));
const PrivacyPolicy = lazy(() => import('./pages/public/PrivacyPolicy'));
const DeleteAccount = lazy(() => import('./pages/public/DeleteAccount'));
const HelpCenter = lazy(() => import('./pages/public/HelpCenter'));
const OrderPage = lazy(() => import('./pages/public/OrderPage'));
const FeedbackPage = lazy(() => import('./pages/public/FeedbackPage'));
const AssetQrPage = lazy(() => import('./pages/lodge/AssetQrPage'));
const NotFound = lazy(() => import('./pages/NotFound'));
import RequireStaff from './components/RequireStaff';
import RequireLodgeAuth from './components/RequireLodgeAuth';
import RedirectIfAuthed from './components/RedirectIfAuthed';
import { ToastProvider } from './components/Toast';
import GlobalLoader from './components/GlobalLoader';
import PageLoader from './components/PageLoader';

// Every page is lazy, so a guest scanning a food QR downloads the order page,
// not the whole owner dashboard.

function App() {
  // ToastProvider sits outside the router, so a toast raised by an action that
  // navigates away survives the navigation and is still read where it lands.
  return (
    <ToastProvider>
      <GlobalLoader />
      <BrowserRouter>
        <Suspense fallback={<PageLoader />}>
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
        </Suspense>
      </BrowserRouter>
    </ToastProvider>
  );
}

export default App;
